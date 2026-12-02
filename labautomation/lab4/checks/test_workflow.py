"""Offline checks of the exported workflow, not live model or recovery claims."""

import asyncio
import json
from pathlib import Path
import sys
import time
from unittest.mock import AsyncMock

import pytest
from agent_framework import AgentResponse, Message
from pydantic import ValidationError
from starlette.testclient import TestClient

ROOT = Path(__file__).resolve().parents[3] / "labs" / "04-deploy"
sys.path.insert(0, str(ROOT / "src" / "support_agent"))

import main
from routing import SupportRoute, route_support
from workflow import TicketOutput, parse_input


@pytest.fixture
def isolated_host(monkeypatch, tmp_path):
    monkeypatch.setenv("AGENTSERVER_STATE_ROOT", str(tmp_path / "responses"))
    for key in (
        "FOUNDRY_HOSTING_ENVIRONMENT", "FOUNDRY_PROJECT_ENDPOINT",
        "AZURE_AI_MODEL_DEPLOYMENT_NAME", "APPLICATIONINSIGHTS_CONNECTION_STRING",
    ):
        monkeypatch.delenv(key, raising=False)


def decision_response():
    decision = SupportRoute.model_validate_json(
        route_support("DEMO-C0317", "Saturday", "account_compromise")
    ).decision
    return AgentResponse(messages=[Message("assistant", decision.model_dump_json())])


def test_native_stored_batch_completes_four_typed_outputs(isolated_host, monkeypatch):
    classifier = AsyncMock(return_value=decision_response())
    monkeypatch.setattr(main, "classify", classifier)
    batch = json.loads((ROOT / "data" / "background-batch.json").read_text())
    with TestClient(main.create_server(configure_observability=None)) as client:
        assert client.get("/readiness").status_code == 200
        created = client.post("/responses", json={
            "input": json.dumps(batch), "background": True, "store": True,
            "stream": False,
        })
        assert created.status_code == 200, created.text
        response_id = created.json()["id"]
        deadline = time.monotonic() + 15
        while True:
            shown = client.get("/responses/" + response_id)
            assert shown.status_code == 200, shown.text
            response = shown.json()
            if response["status"] not in ("queued", "in_progress"):
                break
            assert time.monotonic() < deadline, response
            time.sleep(0.02)
        assert response["status"] == "completed", response
        outputs = [
            TicketOutput.model_validate_json(item["content"][0]["text"])
            for item in response["output"]
        ]
        assert [item.ticket_id for item in outputs] == [
            ticket["ticket_id"] for ticket in batch["tickets"]
        ]
        assert [item.completed for item in outputs] == [1, 2, 3, 4]
        assert [item.status for item in outputs] == [
            "in_progress", "in_progress", "in_progress", "completed",
        ]
        assert all(item.advice_only and item.total == 4 for item in outputs)
        assert classifier.await_count == 4


@pytest.mark.parametrize("change", ["empty", "oversize", "duplicate", "plan", "incident"])
def test_batch_rejects_unbounded_or_preclassified_input(change):
    batch = json.loads((ROOT / "data" / "background-batch.json").read_text())
    if change == "empty":
        batch["tickets"] = []
    elif change == "oversize":
        batch["tickets"] *= 2
    elif change == "duplicate":
        batch["tickets"][1]["ticket_id"] = batch["tickets"][0]["ticket_id"]
    else:
        batch["tickets"][0][change] = "ordinary"
    with pytest.raises(ValidationError):
        parse_input(json.dumps(batch))


def test_model_failure_never_publishes_success(isolated_host, monkeypatch):
    monkeypatch.setattr(main, "classify", AsyncMock(side_effect=RuntimeError("Offline failure")))
    with TestClient(main.create_server(configure_observability=None)) as client:
        response = client.post("/responses", json={
            "input": "Customer DEMO-C0317, Saturday, unauthorized admin.",
            "store": False,
        })
        assert response.status_code == 200, response.text
        assert response.json()["status"] == "failed"
        assert response.json()["output"] == []


@pytest.mark.parametrize("store", [False, True])
def test_foreground_preserves_linked_executed_tool_evidence(isolated_host, monkeypatch, store):
    from agent_framework import BaseChatClient, ChatResponse, Content, FunctionInvocationLayer
    from test_routing import repaired_namespace

    class ScriptedClient(FunctionInvocationLayer, BaseChatClient):
        async def _inner_get_response(self, *, messages, stream, options, **kwargs):
            results = [
                content for message in messages for content in message.contents
                if content.type == "function_result"
            ]
            if results:
                content = Content.from_text(
                    SupportRoute.model_validate_json(results[-1].result)
                    .decision.model_dump_json()
                )
            else:
                content = Content.from_function_call(
                    "offline-route", "route_support", arguments={
                        "customer_id": "DEMO-C0317", "day": "Saturday",
                        "incident": "account_compromise",
                    },
                )
            return ChatResponse(messages=Message("assistant", [content]))

    agent = repaired_namespace()["create_agent"](ScriptedClient())
    monkeypatch.setattr(main, "classify", agent.run)
    with TestClient(main.create_server(configure_observability=None)) as client:
        response = client.post("/responses", json={
            "input": "Customer DEMO-C0317, Saturday, unauthorized admin.",
            "store": store,
        })
        assert response.status_code == 200, response.text
        body = response.json()
        assert body["status"] == "completed", body
        call = next(item for item in body["output"] if item["type"] == "function_call")
        result = next(item for item in body["output"] if item["type"] == "function_call_output")
        assert call["name"] == "route_support"
        assert result["call_id"] == call["call_id"]
        routed = SupportRoute.model_validate_json(result["output"])
        assert routed.customer_id == "DEMO-C0317"
        assert routed.support_plan == "Standard"
        assert routed.decision.priority == "urgent"
