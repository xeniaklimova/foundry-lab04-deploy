# Foundry Lab 4: Deploy it

A 45-minute hands-on lab on releasing a hosted agent in Microsoft Foundry: a
service-desk triage agent is live in dev and prod; participants review a
realistic change request, deploy it as a candidate, watch an evaluation gate
block it, find the cause in a trace, ship the correct fix and promote it to prod.

- [Participant guide](labs/04-deploy/README.md)
- [Facilitator notes](labautomation/lab4/FACILITATOR.md)
- [Organizer preparation](labautomation/lab4/README.md): the platform layer
  (`infra/foundation.bicep`) and the version 1 agent baseline

This repository is the standalone edition of Lab 4 for the
[Foundry bootcamp](https://github.com/JoranBergfeld/foundry-bootcamp). Each
participant needs one resource group with one Foundry account, the projects
`lab4-dev` and `lab4-prod`, the `bootcamp-chat` and `bootcamp-judge` model
deployments, and Application Insights. The organizer scripts create all of it.

Open the repository in the dev container or GitHub Codespaces for PowerShell 7,
Azure CLI, azd with its Foundry extensions, and Python, at the versions pinned in
`labs/04-deploy/tools.json`. No Docker is needed: agents are built remotely.
`./lab.ps1 -Action Tools` checks a machine without signing in, and the
**Lab 4 dev container check** workflow builds the dev container and runs that
check plus the offline lab checks on every push and weekly.
