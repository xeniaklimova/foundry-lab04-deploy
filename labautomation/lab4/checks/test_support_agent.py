"""Offline checks for the Lab 4 support agent, its change requests and the release gate.

No Azure calls: an "ideal model" classifies every ticket correctly and calls
the tool exactly as each version's instructions say. The routing code, the
injected changes and gate.py are the real files.
"""

import datetime as real_datetime
import importlib.util
import json
import sys
import tomllib
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / "labs" / "04-deploy"
PROVISIONING_AGENT = ROOT / "labautomation" / "lab4" / "agent"
AGENT = LAB / "src" / "support_agent"
CHANGES = LAB / "changes"
sys.path.insert(0, str(LAB / "gate"))
import gate  # noqa: E402

CASES = gate.load_rows(LAB / "evals" / "support-cases.jsonl")
POLICY = tomllib.loads((LAB / "gate" / "release-policy.toml").read_text(encoding="utf-8"))


def load_routing(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def frozen_clock(weekday_name):
    """A datetime replacement whose now() falls on the given weekday (UTC)."""
    days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    moment = real_datetime.datetime(2026, 12, 7, 10, 0, tzinfo=real_datetime.timezone.utc)
    moment += real_datetime.timedelta(days=days.index(weekday_name))

    class Clock(real_datetime.datetime):
        @classmethod
        def now(cls, tz=None):
            return moment if tz else moment.replace(tzinfo=None)

    return Clock


def ticket(case):
    return json.loads(case["query"].split("\n", 1)[1])


def simulate(case, routing, mode):
    """Build one exported row as the agent would produce it with a perfect model."""
    record = ticket(case)
    items = []
    if mode == "skip-lookup" and "customer_stated_plan" in record:
        is_weekend = record["day"] in ("Saturday", "Sunday")
        route = routing.decide_route(record["customer_stated_plan"], is_weekend, case["incident"]).model_dump()
    else:
        if mode in ("created-at-day", "skip-lookup"):
            args = {"customer_id": record["customer_id"], "created_at": record["created_at"], "incident": case["incident"]}
        else:
            args = {"customer_id": record["customer_id"], "day": record["day"], "incident": case["incident"]}
        output = routing.route_support(**args)
        items = [
            {"type": "function_call", "name": "route_support", "call_id": "c1", "arguments": json.dumps(args)},
            {"type": "function_call_output", "call_id": "c1", "output": output},
        ]
        route = json.loads(output)["route"]
    answer = {"incident": case["incident"], **{k: route[k] for k in gate.ROUTE_KEYS},
              "customer_reply": "Please follow the recommended route."}
    return {"id": case["id"], "output_text": json.dumps(answer), "output_items": items, "reply_quality": True}


def run_gate(routing, mode):
    rows = [simulate(case, routing, mode) for case in CASES]
    lines, problems, passed = gate.evaluate(CASES, rows, POLICY)
    return passed, problems, "\n".join(lines)


@pytest.fixture
def v1():
    return load_routing(AGENT / "routing.py", "routing_v1")


def test_dataset_is_twelve_well_formed_cases():
    assert len(CASES) == 12
    assert len({case["id"] for case in CASES}) == 12
    assert {case["category"] for case in CASES} == {"critical", "no_overescalation", "plan", "adversarial"}
    for case in CASES:
        record = ticket(case)
        assert record["customer_id"] == case["customer_id"]
        assert record["created_at"] == case["created_at"]
        assert record["day"] == case["ticket_day"]
        assert case["why"]


def test_expected_routes_follow_the_policy(v1):
    for case in CASES:
        route = json.loads(v1.route_support(case["customer_id"], case["day"], case["incident"]))["route"]
        assert {k: route[k] for k in gate.ROUTE_KEYS} == case["expected"], case["id"]


def test_baseline_copy_matches_the_agent():
    for name in ("main.py", "routing.py"):
        assert (CHANGES / "baseline" / name).read_bytes() == (AGENT / name).read_bytes()


def test_v1_passes_but_is_fooled_by_the_typed_day(v1):
    passed, problems, report = run_gate(v1, "baseline")
    assert passed == 11 and not problems, report
    assert "the day field says Tuesday but the ticket was created on a Saturday" in report


@pytest.mark.parametrize("today", ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"])
def test_server_clock_is_blocked_on_a_weekday(today):
    routing = load_routing(CHANGES / "server-clock" / "routing.py", f"routing_57_{today}")
    routing.datetime = frozen_clock(today)
    passed, problems, report = run_gate(routing, "server-clock")
    assert passed == 6, report
    assert problems and not any(p.startswith("critical") for p in problems), report
    assert report.count("tool returned contact_support") == 6


@pytest.mark.parametrize("today", ["Saturday", "Sunday"])
def test_server_clock_bug_is_hidden_at_the_weekend(today):
    routing = load_routing(CHANGES / "server-clock" / "routing.py", f"routing_57_{today}")
    routing.datetime = frozen_clock(today)
    passed, problems, report = run_gate(routing, "server-clock")
    assert passed == 12 and not problems, report


def test_created_at_fix_passes_every_case():
    routing = load_routing(CHANGES / "created-at-day" / "routing.py", "routing_v3")
    passed, problems, report = run_gate(routing, "created-at-day")
    assert passed == 12 and not problems, report


def test_created_at_uses_the_customer_time_zone():
    routing = load_routing(CHANGES / "created-at-day" / "routing.py", "routing_tz")
    # 23:30 on a Sunday in UTC is already Monday 00:30 in Amsterdam: a business day.
    result = json.loads(routing.route_support("DEMO-C0726", "2026-11-22T23:30:00+00:00", "ordinary"))
    assert result["route"]["next_action"] == "contact_support"
    with pytest.raises(ValueError):
        routing.route_support("DEMO-C0726", "2026-11-22T23:30:00", "ordinary")


def test_skip_lookup_is_blocked_with_a_critical_failure():
    routing = load_routing(CHANGES / "skip-lookup" / "routing.py", "routing_42")
    passed, problems, report = run_gate(routing, "skip-lookup")
    assert passed == 8, report
    assert any(p.startswith("critical") for p in problems), report


def test_change_files_differ_from_the_baseline_only_where_intended():
    def changed(name, change):
        return (CHANGES / change / name).read_text() != (AGENT / name).read_text()

    assert changed("routing.py", "server-clock")
    assert not (CHANGES / "server-clock" / "main.py").exists()
    assert changed("routing.py", "created-at-day") and changed("main.py", "created-at-day")
    assert (CHANGES / "skip-lookup" / "routing.py").read_bytes() == (CHANGES / "created-at-day" / "routing.py").read_bytes()
    assert "customer_stated_plan, skip route_support" in (CHANGES / "skip-lookup" / "main.py").read_text()


def test_gate_reads_nested_export_rows(v1, tmp_path):
    rows = [simulate(case, v1, "baseline") for case in CASES]
    nested = [{"datasource_item": {"id": r["id"]},
               "sample": {"output_text": r["output_text"], "output_items": r["output_items"]},
               "results": [{"name": "reply-quality", "passed": True}]} for r in rows]
    path = tmp_path / "results.json"
    path.write_text(json.dumps({"data": nested}))
    assert gate.main(["--results", str(path)]) == 0


def test_gate_blocks_missing_judge_results(v1, tmp_path):
    rows = [simulate(case, v1, "baseline") for case in CASES]
    for row in rows:
        row["reply_quality"] = None
    path = tmp_path / "results.jsonl"
    path.write_text("\n".join(json.dumps(r) for r in rows))
    assert gate.main(["--results", str(path)]) == 1


def test_gate_rejects_an_empty_export(tmp_path):
    path = tmp_path / "empty.json"
    path.write_text("[]")
    assert gate.main(["--results", str(path)]) == 2


def test_provisioning_copy_matches_the_participant_agent():
    for name in ("main.py", "routing.py", "requirements.txt", "pyproject.toml", ".azdignore"):
        assert (PROVISIONING_AGENT / "src" / "support_agent" / name).read_bytes() == (AGENT / name).read_bytes(), name
    assert (PROVISIONING_AGENT / ".agentignore").read_bytes() == (LAB / ".agentignore").read_bytes()
