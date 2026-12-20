# AWDLGuard

Personal macOS (Apple silicon) tool: a C++20 root daemon (`awdlguardd`) that keeps
`awdl0` down, plus an Objective-C++ menu bar dashboard (`AWDLGuard.app`). See README.md.

**Every change follows the `change-workflow` skill** (`.claude/skills/change-workflow/SKILL.md`):
branch → baseline green → test first → smallest change → full suite green, no unintended
behavior change → PR. Never commit to `main`.

Build and test:

```bash
cmake -S . -B build && cmake --build build --parallel && ctest --test-dir build --output-on-failure
```
