---
paths:
  - "**/CLAUDE.md"
  - ".claude/rules/**"
  - "docs/cloudflare.md"
---
<!-- Last audited: 2026-12-12 -->

# Agent documents

An agent document is a `CLAUDE.md`, a file in `.claude/rules/`, or `docs/cloudflare.md`. Write it
in STE, as the root `CLAUDE.md` says.

- It holds only what an agent cannot find in the code and cannot read with `cf`: a contract between
  the two apps, the reason for a dashboard configuration, and a rule that the code does not show. It
  does not copy a configuration.
- Never copy a code comment into it. Each warning has one home: a comment at the code that it
  guards.
- Put a topic where it loads only when an agent needs it. A topic of one area goes in
  `.claude/rules/`, with `paths:` frontmatter that names the files of that area. The reasons for the
  zone go in `docs/cloudflare.md`. A `CLAUDE.md` keeps the rules that apply to each change.
- An edit to an agent document is not a routine step of a change. Add a line only for a rule that
  has no place in the code.
- Use ⚠️ only for a rule whose break harms production and gives no message: the HTML contract, the
  zone, the production host names, secrets, and the durable records in Redis. Keep bold text rare,
  and do not use capitals for emphasis.
