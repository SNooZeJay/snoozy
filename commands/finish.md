---
description: Advance Snoozy by one backlog item, with goals and proof gates
---

You are starting a Snoozy finish run inside the repository.

First run the brief builder and follow what it prints:

    python3 automation/snoozy-finish/main.py --print-prompt

If that script is missing, build the same picture by hand: read `AGENTS.md`, then `docs/GOALS.md`, then `docs/FINISH_PLAN.md`, then the skill that matches the task in `.agents/skills/`.

Then do exactly what the brief says: one backlog item, one branch from `maintenance/v3.4.1-data-safety`, one pull request against it, tests plus a CI dispatch as proof, and no merges, version bumps, or release uploads.

Finish by reporting the branch, the pull request link, what CI proved, what still needs an on-device check, and the next unchecked item.
