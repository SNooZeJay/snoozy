# Snoozy finish automation

One goal: take Snoozy from "works" to "finished", one proven item at a time, without a human retyping the brief every night.

## The pieces

| Path | Role |
| --- | --- |
| `docs/GOALS.md` | Requirements, non-negotiables, and the definition of done. The source of truth. |
| `docs/FINISH_PLAN.md` | Ordered backlog with priority ids. The script parses it, so the format matters. |
| `automation/snoozy-finish/main.py` | Deterministic brief builder. Loads goals, backlog, and every skill, checks the repository invariants, prints the run prompt. No network, no LLM. |
| `.plugin/plugin.json` | Plugin manifest for a plugin-spec automation: conversation runner, `finish` command, daily 03:00 trigger. |
| `commands/finish.md` | The command the plugin runs. It tells the agent to call the script and follow the brief. |

## Run it by hand

```sh
python3 automation/snoozy-finish/main.py --check        # validate goals, plan, skills, iOS-only invariants
python3 automation/snoozy-finish/main.py --next         # print the next priority id
python3 automation/snoozy-finish/main.py --json         # machine readable state
python3 automation/snoozy-finish/main.py --print-prompt # the brief one run receives
```

`--check` exits non-zero when something is structurally wrong, which makes it usable as a pre-flight step in any runner.

## Why the brief lives in a script

A prompt typed into a form goes stale the moment the backlog moves. Here the objectives live in the repository, the backlog moves in the repository, and the prompt is generated from both. Editing `docs/FINISH_PLAN.md` changes the next run. Nothing else has to be re-deployed.

## Add it to OpenHands

Two ways, in order of preference.

1. Plugin spec (best): in the automation setup form, set kind to `plugin`, source `github:SNooZeJay/snoozy`, and the ref to the branch that carries these files. The manifest supplies the entrypoint, the config schema, and the daily trigger. The form still needs an agent profile selected.
2. Prompt (works everywhere): set kind to `prompt` and use a prompt that runs the script, with a fallback to reading the three documents by hand. This is what the current form contains.

Either way the automation needs a repository clone with push access, because every run opens a pull request. Without write access the run can read and plan but cannot ship.

## Rules the script enforces

- At least twelve skills, each with a `name` and a `description`.
- `docs/GOALS.md` keeps its named sections.
- `ios-native/project.yml` exists and no Expo, React Native, npm, or Gradle manifest sits at the repository root.
- The backlog parses and still has work. A cleared backlog is a warning, not a reason to invent features.
