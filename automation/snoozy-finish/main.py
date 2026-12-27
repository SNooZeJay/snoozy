#!/usr/bin/env python3
"""Assemble the brief for one Snoozy finish run.

Reads the goals, the finish backlog, and every installed skill, checks the
repository invariants, and prints either a status report or the run prompt.
Standard library only, no network, no LLM.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path

PLAN_LINE = re.compile(r"^- \[( |x|X)\] \*\*(P\d+)\*\* (.+)$")
REQUIRED_GOAL_SECTIONS = ("North star", "Non-negotiables", "Requirements", "Definition of done", "Anti-goals")
MIN_SKILLS = 12


def find_root() -> Path:
    starts = [Path(__file__).resolve().parent]
    plugin_root = os.environ.get("AUTOMATION_PLUGIN_ROOT")
    if plugin_root:
        starts.insert(0, Path(plugin_root).resolve())
    for start in starts:
        for candidate in (start, *start.parents):
            if (candidate / "docs" / "GOALS.md").is_file() and (candidate / ".agents" / "skills").is_dir():
                return candidate
    raise SystemExit("Cannot find the Snoozy root: docs/GOALS.md and .agents/skills are both required.")


def parse_frontmatter(path: Path) -> dict:
    text = path.read_text(encoding="utf-8")
    if not text.startswith("---"):
        return {}
    parts = text.split("---", 2)
    if len(parts) < 3:
        return {}
    fields: dict = {}
    key = None
    for raw in parts[1].splitlines():
        line = raw.rstrip()
        if not line.strip():
            continue
        if raw[:1].isspace() and key:
            fields[key] = (fields.get(key, "") + " " + line.strip()).strip()
            continue
        if ":" in line:
            key, value = line.split(":", 1)
            key = key.strip()
            fields[key] = value.strip().lstrip(">|").strip()
    return fields


def load_skills(root: Path) -> list:
    skills = []
    for directory in sorted((root / ".agents" / "skills").iterdir()):
        skill_file = directory / "SKILL.md"
        if not directory.is_dir() or not skill_file.is_file():
            continue
        meta = parse_frontmatter(skill_file)
        skills.append(
            {
                "folder": directory.name,
                "name": meta.get("name", directory.name),
                "description": meta.get("description", ""),
            }
        )
    return skills


def load_plan(root: Path) -> list:
    items = []
    for line in (root / "docs" / "FINISH_PLAN.md").read_text(encoding="utf-8").splitlines():
        match = PLAN_LINE.match(line.strip())
        if not match:
            continue
        items.append(
            {
                "id": match.group(2),
                "done": match.group(1).lower() == "x",
                "text": match.group(3).strip(),
            }
        )
    return items


def check(root: Path) -> tuple:
    """Returns (problems, warnings)."""
    problems: list = []
    warnings: list = []

    goals = (root / "docs" / "GOALS.md").read_text(encoding="utf-8")
    for section in REQUIRED_GOAL_SECTIONS:
        if section.lower() not in goals.lower():
            problems.append(f"docs/GOALS.md is missing the '{section}' section")

    if not (root / "ios-native" / "project.yml").is_file():
        problems.append("ios-native/project.yml is missing; XcodeGen cannot build the app")

    for legacy in ("package.json", "app.json", "app.config.js", "build.gradle"):
        if (root / legacy).exists():
            problems.append(f"{legacy} exists at the repository root; this repository is iOS only")

    skills = load_skills(root)
    if len(skills) < MIN_SKILLS:
        problems.append(f"only {len(skills)} skills found, expected at least {MIN_SKILLS}")
    for skill in skills:
        if not skill["description"]:
            problems.append(f"{skill['folder']}: SKILL.md has no description")
        if skill["name"] != skill["folder"]:
            warnings.append(f"{skill['folder']}: frontmatter name '{skill['name']}' differs from its folder")

    plan = load_plan(root)
    if not plan:
        problems.append("docs/FINISH_PLAN.md has no parsable items")
    elif all(item["done"] for item in plan):
        warnings.append("no unchecked backlog items remain; review docs/GOALS.md before calling this finished")
    elif not any(item["id"] in ("P1", "P2") for item in plan if not item["done"]):
        warnings.append("all P1 and P2 items are checked; the next run should review the goals instead")

    return problems, warnings


def next_item(plan: list) -> dict:
    for item in plan:
        if not item["done"]:
            return item
    return {}


def build_prompt(root: Path, skills: list, plan: list) -> str:
    goals = (root / "docs" / "GOALS.md").read_text(encoding="utf-8").strip()
    item = next_item(plan)
    skill_lines = "\n".join(f"- `{s['folder']}`: {s['description']}" for s in skills)

    if item:
        task = f"**{item['id']}** {item['text']}"
    else:
        task = (
            "The backlog is clear. Do not invent work: re-read docs/GOALS.md, "
            "write down any requirement the app does not meet, add it to "
            "docs/FINISH_PLAN.md with a priority, and stop."
        )

    backlog = "\n".join(f"- [{'x' if e['done'] else ' '}] **{e['id']}** {e['text']}" for e in plan)

    return f"""# Snoozy finish run

You are advancing Snoozy, a native SwiftUI iPhone music player (iOS 17+, one XcodeGen target, GitHub Actions as the only build system). This repository is iOS only: there is no package.json, Expo, React Native, Gradle, or Android target. Never introduce them.

## Load your context before touching code

1. `AGENTS.md`, then the skills below (read the one you need, not all of them).
2. `docs/GOALS.md`, the definition of done.
3. `docs/FINISH_PLAN.md`, the ordered backlog.
4. `docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md` when the task needs a device.

## Installed skills

{skill_lines}

## This run's task

{task}

Ship exactly this one item. Do not bundle a second improvement, a refactor, or a version bump into it.

## Branch and scope

- Cut one branch from `maintenance/v3.4.1-data-safety` named `finish/<topic>`. Never commit to `main`, `release/*`, or `maintenance/*`.
- One pull request per run, opened against `maintenance/v3.4.1-data-safety`.
- Never merge, never force-push, never delete a branch, never bump `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION`, never upload to the `v3.4.1` release.
- Never change the `SnoozyStore` file name or the persisted key names. Playlists and favorites must survive every change.

## Proof, in order

1. Add or update an XCTest for the logic you changed. Pure logic types are the preferred seam.
2. Dispatch `ios-tests.yml` on your branch and read the annotations. You cannot run xcodebuild on Linux.
3. For interface work also dispatch `ios-ui-screenshots.yml` and look at the artifact.
4. Tick the backlog item in `docs/FINISH_PLAN.md` only when the proof exists.
5. If CI is red after two fix attempts, stop, leave the branch pushed, and report the failing file and line instead of guessing.

## Remaining backlog

{backlog}

## Report back

State the branch, the pull request link, what CI proved, what still needs an on-device check, and the next unchecked item.

## Goals, for reference

{goals}
"""


def main() -> int:
    parser = argparse.ArgumentParser(description="Assemble the brief for one Snoozy finish run.")
    parser.add_argument("--check", action="store_true", help="validate goals, plan, and skills; exit 1 on problems")
    parser.add_argument("--print-prompt", action="store_true", help="print the run prompt (default)")
    parser.add_argument("--next", action="store_true", help="print the next backlog item id")
    parser.add_argument("--json", action="store_true", help="print the collected state as JSON")
    parser.add_argument("--write", metavar="PATH", help="also write the prompt to PATH")
    args = parser.parse_args()

    root = find_root()
    skills = load_skills(root)
    plan = load_plan(root)

    if args.json:
        print(json.dumps({"root": str(root), "skills": skills, "plan": plan}, indent=2))
        return 0

    if args.next:
        item = next_item(plan)
        if not item:
            print("backlog clear")
            return 0
        print(item["id"])
        return 0

    problems, warnings = check(root)
    if args.check:
        print(f"root: {root}")
        print(f"skills: {len(skills)}")
        print(f"backlog: {sum(1 for i in plan if not i['done'])} open of {len(plan)}")
        for warning in warnings:
            print(f"WARN: {warning}")
        for problem in problems:
            print(f"FAIL: {problem}")
        if problems:
            return 1
        print("OK")
        return 0

    prompt = build_prompt(root, skills, plan)
    for problem in problems:
        print(f"WARN: {problem}", file=sys.stderr)
    print(prompt)
    if args.write:
        Path(args.write).write_text(prompt, encoding="utf-8")
        print(f"WARN: wrote {args.write}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
