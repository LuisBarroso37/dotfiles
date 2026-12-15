# Simple English hooks for OpenCode

This local plugin includes the Simple English rules before each model call. It covers normal replies, tool continuations, compaction, transient generation, and titles.

The plugin reads `~/.config/opencode/simple-english.md` on each call. If the instructions already contain those rules, it adds only a reminder. Chezmoi manages the full skill at `~/.config/opencode/skills/simple-english/SKILL.md`.

The checker reports issues from the previous reply and Markdown that a tool changed. It reports only changed document lines, with surrounding sentence context. It excludes code fences, inline code, and agent-internal files. It skips documents over one million bytes. Shell commands do not trigger the file check.

The checks are advisory. They do not rewrite responses, block tools, create extra model calls, or guarantee compliance. A checker failure produces a reminder to review the writing without the checker.

Run the tests:

```sh
node --test ~/.config/opencode/simple-english-hooks/index.test.mjs
python3 ~/.config/opencode/simple-english-hooks/vendor/ste_lint.py --self-test
```

The activation follows the Claude Code and Codex hooks in [Simple English v3.0.1](https://github.com/AminBlg/SimpleEnglish/tree/v3.0.1/src/hooks). The reply checks and document checks follow the Claude Code advisory hooks. Codex provides only activation.

The files in `vendor/` come from that release and retain its MIT license. Updates to the installed skill do not update this pinned checker.
