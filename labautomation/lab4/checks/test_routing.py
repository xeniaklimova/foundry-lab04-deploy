import asyncio
import itertools
from pathlib import Path
import re
import sys
from unittest.mock import Mock

import pytest
from pydantic import ValidationError

ROOT = Path(__file__).resolve().parents[3] / "labs" / "04-deploy"
sys.path.insert(0, str(ROOT / "src" / "support_agent"))

from main import create_agent
from routing import SupportResponse, SupportRoute, route_support


@pytest.mark.parametrize(
    "customer_id,day,incident",
    list(itertools.product(
        ["DEMO-C0317", "DEMO-C0519"],
        ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"],
        ["account_compromise", "organization_outage"],
    )),
)
def test_urgent_incidents_override_plan_and_day(customer_id, day, incident):
    result = SupportRoute.model_validate_json(
        route_support(customer_id, day, incident)
    ).decision
    assert (result.priority, result.channel, result.next_action) == (
        "urgent", "realtime", "escalate_now"
    )


@pytest.mark.parametrize(
    "customer_id,plan", [("DEMO-C0317", "Standard"), ("DEMO-C0519", "Premium")]
)
@pytest.mark.parametrize(
    "day", ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
)
def test_ordinary_support_coverage(customer_id, plan, day):
    routed = SupportRoute.model_validate_json(route_support(customer_id, day, "ordinary"))
    assert routed.customer_id == customer_id
    assert routed.support_plan == plan
    result = routed.decision
    assert result.priority == "normal"
    if plan == "Standard" and day in ("Saturday", "Sunday"):
        assert (result.channel, result.next_action) == ("ticket", "open_ticket")
    else:
        assert (result.channel, result.next_action) == ("realtime", "contact_support")


@pytest.mark.parametrize(
    "changes",
    [
        {"priority": "high"},
        {"channel": "email"},
        {"next_action": "page_team"},
        {"reason": ""},
        {"reason": "  \n"},
        {"reason": 42},
        {"ticket_id": "invented"},
    ],
)
def test_response_rejects_out_of_contract_values(changes):
    fields = dict(
        priority="normal", channel="ticket", next_action="open_ticket", reason="Advice."
    )
    with pytest.raises(ValidationError):
        SupportResponse(**(fields | changes))


@pytest.mark.parametrize(
    "arguments",
    [
        ("Unknown", "Saturday", "ordinary"),
        ("DEMO-C0317", "tomorrow", "ordinary"),
        ("DEMO-C0317", "Saturday", "outage"),
    ],
)
def test_tool_rejects_unknown_facts(arguments):
    with pytest.raises(ValidationError):
        route_support(*arguments)


def test_unknown_account_and_caller_supplied_plan_cannot_choose_entitlement():
    with pytest.raises(ValueError, match="Unknown customer_id: DEMO-C9999"):
        route_support("DEMO-C9999", "Sunday", "ordinary")
    with pytest.raises(ValidationError):
        route_support("DEMO-C0941", "Sunday", "ordinary", plan="Standard")


def repaired_namespace():
    """Apply the reference in memory without modifying the distributed starter."""
    lines = (ROOT / "src" / "support_agent" / "main.py").read_text().splitlines(True)
    namespace = {"__name__": "support_agent_repaired"}
    exec(compile("".join(lines), "main.py", "exec"), namespace)
    assert not namespace["create_agent"](Mock()).default_options["tools"]
    patch = (ROOT / "workshop" / "solution.patch").read_text().splitlines(True)
    output, cursor, index = [], 0, 0
    while index < len(patch):
        match = re.match(r"@@ -(\d+)(?:,\d+)? \+\d+(?:,\d+)? @@", patch[index])
        if not match:
            index += 1
            continue
        start = int(match[1]) - 1
        output.extend(lines[cursor:start])
        cursor = start
        index += 1
        while index < len(patch) and not patch[index].startswith("@@"):
            marker, text = patch[index][0], patch[index][1:]
            if marker in (" ", "-"):
                assert lines[cursor] == text, "Repair reference no longer matches starter"
                cursor += 1
            if marker in (" ", "+"):
                output.append(text)
            index += 1
    output.extend(lines[cursor:])
    exec(compile("".join(output), "solution.patch", "exec"), namespace)
    return namespace


def test_starter_is_tool_free():
    assert not create_agent(Mock()).default_options["tools"]


def test_repair_registers_executable_shared_tools():
    repaired = repaired_namespace()["create_agent"](Mock())
    tools = repaired.default_options["tools"]
    assert {tool.name for tool in tools} == {"route_support", "consult_reference"}
    schema = tools[0].parameters()
    assert set(schema["properties"]) == set(schema["required"]) == {
        "customer_id", "day", "incident"
    }
    assert schema["properties"]["customer_id"]["pattern"] == r"^DEMO-C[0-9]{4}$"
    reference_schema = tools[1].parameters()
    assert set(reference_schema["properties"]) == set(reference_schema["required"]) == {"url"}
    assert set(reference_schema["properties"]["url"]["enum"]) == {
        "https://learn.microsoft.com/en-us/entra/identity/authentication/concept-mfa-howitworks",
        "https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html",
    }
    result = asyncio.run(
        tools[0].invoke(
            arguments={
                "customer_id": "DEMO-C0317",
                "day": "Sunday",
                "incident": "organization_outage",
            },
            skip_parsing=True,
        )
    )
    routed = SupportRoute.model_validate_json(result)
    assert routed.customer_id == "DEMO-C0317"
    assert routed.support_plan == "Standard"
    decision = routed.decision
    assert (decision.priority, decision.channel, decision.next_action) == (
        "urgent", "realtime", "escalate_now"
    )
    assert repaired.default_options["response_format"] is SupportResponse
    assert repaired.default_options["store"] is False


def test_repair_replaces_legacy_instructions_not_only_tools():
    from main import INSTRUCTIONS

    repaired = repaired_namespace()["INSTRUCTIONS"]
    assert "Assume Standard" in INSTRUCTIONS
    assert "First apply plan and day" in INSTRUCTIONS
    assert "Assume Standard" not in repaired
    assert "For every request, infer the incident" in repaired
    assert "Call route_support(customer_id, day, incident)" in repaired
    assert "never guess a plan" in repaired
    assert "do not retry, invent content" in repaired


def test_native_client_and_host_construct_without_a_model_request():
    from agent_framework.foundry import FoundryChatClient
    from agent_framework_foundry_hosting import ResponsesHostServer

    client = FoundryChatClient(
        project_endpoint="https://support-test.invalid/api/projects/offline",
        model="offline-only",
        credential=Mock(),
    )
    host = ResponsesHostServer(create_agent(client), configure_observability=None)
    assert host is not None
    asyncio.run(client.close())


def test_repaired_agent_executes_tool_loop_without_a_live_model():
    from agent_framework import (
        BaseChatClient, ChatResponse, Content, FunctionInvocationLayer, Message
    )

    class ScriptedClient(FunctionInvocationLayer, BaseChatClient):
        async def _inner_get_response(self, *, messages, stream, options, **kwargs):
            assert not stream
            results = [
                content
                for message in messages
                for content in message.contents
                if content.type == "function_result"
            ]
            if results:
                return ChatResponse(
                    messages=Message("assistant", [Content.from_text(
                        SupportRoute.model_validate_json(results[-1].result)
                        .decision.model_dump_json()
                    )])
                )
            return ChatResponse(
                messages=Message(
                    "assistant",
                    [
                        Content.from_function_call(
                            "offline-routing",
                            "route_support",
                            arguments={
                                "customer_id": "DEMO-C0317",
                                "day": "Saturday",
                                "incident": "account_compromise",
                            },
                        )
                    ],
                )
            )

    agent = repaired_namespace()["create_agent"](ScriptedClient())
    response = asyncio.run(agent.run(
        "Customer DEMO-C0317, Saturday, unauthorized administrator changes."
    ))
    decision = SupportResponse.model_validate_json(response.text)
    assert decision.priority == "urgent"
    assert any(
        content.type == "function_result"
        for message in response.messages
        for content in message.contents
    )
