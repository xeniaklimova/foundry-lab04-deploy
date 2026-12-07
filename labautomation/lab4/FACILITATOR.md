# Lab 4 facilitator notes

The participant guide is `labs/04-deploy/README.md`. These notes are for the
presenter and helpers only.

## The story in one minute

| Version | Where "day" comes from | Gate (expected) |
|---|---|---|
| 1, provisioned and live | The `day` field the customer typed | PASS, 11/12: fooled by the `wrong-day` ticket |
| N, change #57 | The server clock now, in UTC | BLOCKED, 6/12, no critical failure |
| M, change #58 | `created_at`, in the customer's time zone from the CRM | PASS, 12/12 |
| Extra, change #42 on top of #58 | The customer's own plan claim, no lookup | BLOCKED, 8/12, critical failure |

The point of #57: the model does everything right (correct incident, sends
`day: "Saturday"`), the tool ignores the day. Agent failures are not always
the model's fault, and a valid concern can still produce a wrong fix.

These results come from offline simulation with a perfect model
(`labautomation/lab4/checks/test_support_agent.py`). A real model can miss a subtle ticket;
rehearse and look at which cases flip.

## Before the event

- [ ] The **Lab 4 dev container check** workflow is green on the commit you hand out.
      If it fails on the weekly run, a tool changed upstream: update `tools.json`
      only after rehearsing with the new version.
- [ ] Open one Codespace yourself and run `./lab.ps1 -Action Tools`.

- [ ] Rehearse on a **weekday**. #57 only fails when the server clock is on a
      weekday; at the weekend it passes 12/12, which is itself the lesson about
      tests that depend on the current date.
- [ ] Run the whole lab once with an account that has exactly the
      participants' roles (Foundry User on the account, Owner on the
      resource group).
- [ ] Export one real evaluation run and check that `gate/gate.py` reads it
      (`normalize()` lists the field paths it tries). If the export lacks tool
      calls (`output_items`), the tool check fails for every case: fix the paths
      before the event.
- [ ] Check that provisioning pinned version 1 (participants' Preflight shows
      `version 1, 100%`). If the pin warning appeared in provisioning logs,
      participants pin in the portal as step 2 describes.
- [ ] Run one evaluation per participant at the same time, at realistic room
      size, to see whether `bootcamp-chat` or `bootcamp-judge` returns 429s.
      Fallback: participants run their evaluation a minute apart, or the
      presenter shows the expected gate output.
- [ ] Confirm `lab4-dev` has **no** telemetry connection and `lab4-prod` has
      `lab4-prod-telemetry` (both come from `infra/foundation.bicep`).

## Timing

| Minutes | Step |
|---|---|
| 0-3 | 1. Two layers |
| 3-11 | 2. Configure and read the agent (explain, do not rush) |
| 11-14 | 3. Call version 1 |
| 14-21 | 4. Telemetry: connection + role grant; explain TPM while waiting |
| 21-24 | 5. Review #57 ("would you approve this?") |
| 24-27 | 6. Deploy the candidate |
| 27-33 | 7. Gate BLOCKED, read a trace |
| 33-39 | 8. Restore, #58, deploy, start the second evaluation and discuss while it runs |
| 39-42 | 9. Activate in dev |
| 42-45 | 10. Promote to prod |
| Recap | Presenter demo: private deployment with CI/CD running the same gate |

## Fallbacks

- A participant's deploy or evaluation fails twice: show the expected gate
  output on screen and let them continue from the next step.
- Traces still empty after step 9: check the connection and the role grant
  (`./lab.ps1 -Action GrantTelemetry -Environment dev` repeats the grant).
- Someone activated #57 by mistake: select version `M` (or version 1) in
  **Active version > Edit**. Activation never needs a rebuild.
