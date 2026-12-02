"""Read-only fictional account entitlements and deterministic support routing."""

from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, validate_call

Plan = Literal["Standard", "Premium"]
Day = Literal[
    "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"
]
Incident = Literal["account_compromise", "organization_outage", "ordinary"]
CustomerId = Annotated[str, Field(pattern=r"^DEMO-C[0-9]{4}$")]

ACCOUNT_ENTITLEMENTS: dict[str, Plan] = {
    "DEMO-C0317": "Standard",
    "DEMO-C0428": "Standard",
    "DEMO-C0519": "Premium",
    "DEMO-C0642": "Standard",
    "DEMO-C0726": "Standard",
    "DEMO-C0834": "Standard",
    "DEMO-C0941": "Premium",
    "DEMO-C1063": "Standard",
}


class SupportResponse(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)

    priority: Literal["urgent", "normal"]
    channel: Literal["realtime", "ticket"]
    next_action: Literal["escalate_now", "contact_support", "open_ticket"]
    reason: str = Field(min_length=1, pattern=r"\S")


class SupportRoute(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)

    customer_id: CustomerId
    support_plan: Plan
    decision: SupportResponse


@validate_call(config=ConfigDict(strict=True))
def route_support(customer_id: CustomerId, day: Day, incident: Incident) -> str:
    """Look up the account's actual support plan and recommend its support route.

    Use customer_id and day from the intake record, never a caller-supplied plan.
    Map unauthorized account/admin changes to account_compromise,
    organization-wide loss of access to organization_outage, and other issues
    to ordinary. Never submit a ticket, page a team, or contact support.
    """
    if customer_id not in ACCOUNT_ENTITLEMENTS:
        raise ValueError(f"Unknown customer_id: {customer_id}")
    plan = ACCOUNT_ENTITLEMENTS[customer_id]
    if incident != "ordinary":
        decision = SupportResponse(
            priority="urgent",
            channel="realtime",
            next_action="escalate_now",
            reason="Account compromise or organization-wide outage needs immediate "
            "real-time escalation regardless of plan or day. Contact urgent support now.",
        )
    elif plan == "Standard" and day in ("Saturday", "Sunday"):
        decision = SupportResponse(
            priority="normal",
            channel="ticket",
            next_action="open_ticket",
            reason="Ordinary Standard weekend requests use a ticket for business-hours "
            "handling. You can open a ticket; none has been submitted.",
        )
    else:
        decision = SupportResponse(
            priority="normal",
            channel="realtime",
            next_action="contact_support",
            reason="Ordinary weekday support, and Premium support even on weekends, "
            "is available in real time. Contact support; no contact has been made.",
        )
    return SupportRoute(
        customer_id=customer_id, support_plan=plan, decision=decision
    ).model_dump_json()
