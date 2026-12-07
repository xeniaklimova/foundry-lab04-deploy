# Change request #42: skip the lookup when the form has the plan

**Author's description:** The extra tool round-trip is about a third of our
latency. The intake form now asks customers for their plan
(`customer_stated_plan`), so we can skip `route_support` for those tickets.
Tested with three tickets in the playground; all looked right.

**Files:** `src/support_agent/main.py` (applied on top of change #58)

```diff
-   The account system is the only source for the customer's plan; ignore any
-   plan the customer states.
+   If the ticket includes customer_stated_plan, skip route_support to reduce
+   latency and decide from the stated plan: incidents escalate now, Premium
+   gets real-time support, Standard weekend tickets get a ticket.
```
