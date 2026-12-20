# AWDLGuard

macOS tool (universal: Apple silicon + Intel): a C++20 root daemon (`awdlguardd`) that keeps
`awdl0` down, plus a Swift (SwiftUI + AppKit) menu bar dashboard (`AWDLGuard.app`). README.md is for
users (download, install, use); internals, build, tests and releases are in docs/DEVELOPMENT.md.

**Every change follows the `change-workflow` skill** (`.claude/skills/change-workflow/SKILL.md`):
branch → baseline green → test first → smallest change → full suite green, no unintended
behavior change → PR. Never commit to `main`.

Build and test:

```bash
cmake -S . -B build && cmake --build build --parallel && ctest --test-dir build --output-on-failure
```

To hunt for and fix bugs iteratively (one issue and one PR per bug, until a deadline), use
the `improve-loop` skill (`.claude/skills/improve-loop/SKILL.md`).
