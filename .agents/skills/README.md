<!-- sauron:start (managed by Sauron; edit outside this block) -->
# .agents/skills

Shared Agent Skills folder (https://agentskills.io). Each skill is a folder containing a `SKILL.md`.

## Format

```text
.agents/skills/<name>/SKILL.md
```

`SKILL.md` starts with YAML frontmatter holding `name` (must match the folder name) and `description` (what the skill does and when to use it), followed by Markdown instructions:

```markdown
---
name: my-skill
description: One sentence on what this skill does and when to use it.
---

# My Skill

Step-by-step instructions.
```

## Runtimes Reading This Folder

- Verified: Cursor, GitHub Copilot, Windsurf, Gemini CLI, omp.
<!-- unverified: Codex and Pi docs reference .agents/skills but discovery is not confirmed -->
- Unverified: Codex, Pi.

## Adding a Skill

- Run `sauron add <skill>` to install a Sauron skill into `.agents/skills/<skill>/SKILL.md`.
- Or create `.agents/skills/<name>/SKILL.md` by hand using the format above.
<!-- sauron:end -->

## Installed Skills

Ten project skills, all prefixed `snoozy-`, in four groups. Each one is loaded on demand, so the descriptions do the routing.

### Build and ship

| Skill | Use when |
| --- | --- |
| `snoozy-ios-build` | Generating the project, building, or running `SnoozyTests` on macOS |
| `snoozy-ci-verify` | There is no Mac and CI must be dispatched and read |
| `snoozy-release-ipa` | Cutting an unsigned IPA and publishing it to the Sideloadly release |

### Architecture and core systems

| Skill | Use when |
| --- | --- |
| `snoozy-architecture` | Deciding where code belongs, or tracing data flow |
| `snoozy-persistence` | Touching `SnoozyStore`, library data, or anything that risks user playlists |
| `snoozy-playback` | Changing audio, queue behavior, crossfade, EQ, or Lock Screen controls |
| `snoozy-streaming` | Changing online catalogs, stream resolution, or the stream cache |

### Interface

| Skill | Use when |
| --- | --- |
| `snoozy-design-system` | Changing any screen, glass surface, theme token, or animation |

### Practice

| Skill | Use when |
| --- | --- |
| `snoozy-testing-tdd` | Adding tests, or deciding what a change needs to prove |
| `snoozy-swift-style` | Writing Swift or a commit message here |

## Maintenance

- Skills are versioned with the repository. A change to behavior that a skill describes must update that skill in the same commit.
- Keep `name` equal to the folder name and keep the `description` in the shape "what it does, then when to use it". A vague description is a skill nobody loads.
- Prefer editing an existing skill over adding a near duplicate. Ten sharp skills beat thirty thin ones.
- Nothing here may contain credentials, signed stream URLs, or device identifiers.
- `.opencode/agents/*.md` holds the Sauron Fellowship sub-agents. They are generic personas; these skills are the project-specific knowledge. Do not duplicate one into the other.

