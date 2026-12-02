# Foundry Lab 4

Two entry points, one support-routing application:

- [Participant walkthrough](labs/04-deploy/README.md): native deployment,
  evaluation, background responses, and dev/test network-policy comparison.
- [Maintainer provisioning and rehearsal](labautomation/lab4/README.md):
  reusable access/policy layer and a separately approved fresh-foundation path.

This repository is the local integration edition for the
[Foundry bootcamp](https://github.com/JoranBergfeld/foundry-bootcamp).
The lab needs **one Foundry account and two projects**, `lab4-dev` and
`lab4-test`, sharing one model deployment and monitoring resources. Develop,
evaluate and repair the agent in dev, then release the repaired source to test
and compare Audit versus Enforced network behavior. No second Foundry account,
AI Gateway, or other bootcamp lab is required.

The two projects simulate an environment boundary, not production isolation.
Promotion is an evaluation-reviewed source redeployment, not an immutable
artifact transfer. Capacity tuning and wider bootcamp restructuring are outside
this lab's scope.

This repository contains no assigned Azure values or deployment state.
Infrastructure execution requires a separate resource, cost, and cleanup review.
Offline checks do not establish participant-only authorization or live readiness.
