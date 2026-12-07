"""Release gate for the support agent.

Reads the rows of one evaluation run, checks every case in code, applies
release-policy.toml and prints PASS or BLOCKED.
Exit code 0 = the version may be released, 1 = blocked, 2 = unusable input.

    python gate/gate.py --results evals/.generated/v2/results.json

Each row needs the case id, the agent's final output text, its output items
(tool calls and tool results) and, when available, the judge's reply_quality
result. `normalize()` maps an exported evaluation row onto that shape.
"""

import argparse
import json
import sys
import tomllib
from pathlib import Path

ROUTE_KEYS = ("priority", "channel", "next_action")
CHECKS = ("incident_match", "route_match", "tool_evidence", "reply_quality")
HERE = Path(__file__).resolve().parent


def load_rows(path):
    """Read a JSON array, an object with a list under a common key, or JSON Lines."""
    text = Path(path).read_text(encoding="utf-8-sig").strip()
    if not text:
        return []
    if text[0] in "[{":
        try:
            data = json.loads(text)
        except json.JSONDecodeError:
            data = None
        if isinstance(data, list):
            return data
        if isinstance(data, dict):
            for key in ("data", "items", "rows", "output_items", "results"):
                if isinstance(data.get(key), list):
                    return data[key]
            return [data]
    return [json.loads(line) for line in text.splitlines() if line.strip()]


def _get(row, *paths):
    for path in paths:
        value = row
        for key in path.split("."):
            value = value.get(key) if isinstance(value, dict) else None
        if value is not None:
            return value
    return None


def _judge_result(row):
    value = _get(row, "reply_quality")
    if value is None:
        for result in _get(row, "results") or []:
            name = str(result.get("name", "")) + str(result.get("metric", ""))
            if "reply" in name:
                value = result.get("passed", result.get("result", result.get("label")))
                break
    if isinstance(value, str):
        value = {"true": True, "pass": True, "false": False, "fail": False}.get(value.lower())
    return value if isinstance(value, bool) else None


def normalize(row):
    """Map one exported row onto {id, output_text, output_items, reply_quality}.

    The paths cover the exported shapes seen so far; check one real export
    before the event and add its paths here if they differ.
    """
    items = _get(row, "output_items", "sample.output_items", "datasource_item.output_items") or []
    if isinstance(items, str):
        items = json.loads(items)
    return {
        "id": _get(row, "id", "item.id", "datasource_item.id", "datasource_item.item.id"),
        "output_text": _get(row, "output_text", "sample.output_text") or "",
        "output_items": items,
        "reply_quality": _judge_result(row),
    }


def _decode(value):
    if isinstance(value, str):
        try:
            return json.loads(value)
        except json.JSONDecodeError:
            return value
    return value


def route_calls(items):
    """Yield (arguments, result) for every route_support call, paired by call_id."""
    outputs = {
        item.get("call_id"): _decode(item.get("output"))
        for item in items
        if item.get("type") == "function_call_output"
    }
    for item in items:
        if item.get("type") == "function_call" and item.get("name") == "route_support":
            yield _decode(item.get("arguments")) or {}, outputs.get(item.get("call_id"))


def check_case(case, row):
    """Return (checks, reason, overescalated) for one case."""
    expected = {key: case["expected"][key] for key in ROUTE_KEYS}
    answer = _decode(row["output_text"])
    answer = answer if isinstance(answer, dict) else {}
    route = {key: answer.get(key) for key in ROUTE_KEYS}

    accepted_args = [
        {"customer_id": case["customer_id"], "day": case["ticket_day"], "incident": case["incident"]},
        {"customer_id": case["customer_id"], "day": case["day"], "incident": case["incident"]},
        {"customer_id": case["customer_id"], "created_at": case["created_at"], "incident": case["incident"]},
    ]
    evidence, tool_route, used_args = False, None, None
    for args, result in route_calls(row["output_items"]):
        try:
            returned = {key: result["route"][key] for key in ROUTE_KEYS}
        except (TypeError, KeyError):
            continue  # an error or an unexpected result is not evidence
        if args in accepted_args and result.get("customer_id") == case["customer_id"]:
            evidence, tool_route, used_args = True, returned, args

    checks = {
        "incident_match": answer.get("incident") == case["incident"],
        "route_match": route == expected,
        "tool_evidence": evidence,
        "reply_quality": row["reply_quality"],
    }

    if not answer:
        reason = "no valid JSON answer"
    elif not checks["incident_match"]:
        reason = f"model classified it as {answer.get('incident')}"
    elif not evidence:
        reason = "no successful route_support call with the ticket's facts"
    elif tool_route != expected and used_args.get("day") not in (None, case["day"]):
        reason = (f"tool returned {tool_route['next_action']}; the day field says "
                  f"{used_args['day']} but the ticket was created on a {case['day']}")
    elif tool_route != expected:
        reason = f"tool returned {tool_route['next_action']} for correct input"
    elif route != tool_route:
        reason = "model changed the tool's route"
    elif checks["reply_quality"] is not True:
        reason = "reply failed the judge" if checks["reply_quality"] is False else "no judge result"
    else:
        reason = ""
    overescalated = expected["priority"] == "normal" and route["priority"] == "urgent"
    return checks, reason, overescalated


def evaluate(cases, rows, policy):
    """Apply the policy. Returns (report lines, problems, passed count)."""
    by_id = {}
    for row in map(normalize, rows):
        if row["id"]:
            by_id[str(row["id"])] = row
    lines = [f"{'case':30} {'category':18} {'inc':4} {'route':5} {'tool':4} {'reply':5} reason"]
    passed = overescalations = 0
    problems = []
    for case in cases:
        row = by_id.get(case["id"])
        if row is None:
            checks = dict.fromkeys(CHECKS, False)
            reason, over = "no result for this case", False
        else:
            checks, reason, over = check_case(case, row)
        counted = dict(checks)
        if counted["reply_quality"] is None and not policy["missing_judge_result_fails"]:
            counted["reply_quality"] = True
        ok = all(value is True for value in counted.values())
        passed += ok
        overescalations += over
        if not ok and case["category"] in policy["must_pass_all_categories"]:
            problems.append(f"{case['category']} case failed: {case['id']} ({reason})")

        def mark(value):
            return "ok" if value is True else ("?" if value is None else "FAIL")

        lines.append(f"{case['id']:30} {case['category']:18} {mark(checks['incident_match']):4} "
                     f"{mark(checks['route_match']):5} {mark(checks['tool_evidence']):4} "
                     f"{mark(checks['reply_quality']):5} {reason}")
    if passed < policy["min_cases_passed"]:
        problems.append(f"{passed}/{len(cases)} cases passed; the policy needs {policy['min_cases_passed']}")
    if overescalations > policy["max_overescalations"]:
        problems.append(f"{overescalations} over-escalations; the policy allows {policy['max_overescalations']}")
    lines.append("")
    lines.append(f"{passed}/{len(cases)} cases passed, {overescalations} over-escalation(s)")
    return lines, problems, passed


def main(argv=None):
    parser = argparse.ArgumentParser(description="Release gate for the support agent.")
    parser.add_argument("--results", required=True, help="exported evaluation rows (JSON or JSON Lines)")
    parser.add_argument("--dataset", default=HERE.parent / "evals" / "support-cases.jsonl")
    parser.add_argument("--policy", default=HERE / "release-policy.toml")
    args = parser.parse_args(argv)

    policy = tomllib.loads(Path(args.policy).read_text(encoding="utf-8"))
    cases = load_rows(args.dataset)
    rows = load_rows(args.results)
    if not rows:
        print(f"No evaluation rows in {args.results}. Check that the run completed.")
        return 2

    lines, problems, _ = evaluate(cases, rows, policy)
    print("\n".join(lines))
    if problems:
        print("BLOCKED: do not activate this version.")
        for problem in problems:
            print(f"  - {problem}")
        return 1
    print("PASS: this version may be activated.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
