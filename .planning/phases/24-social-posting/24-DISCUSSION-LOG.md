# Phase 24: Social Posting - Discussion Log

> **Audit trail only.** Do not use as input to planning, research, or execution agents.
> Decisions are captured in CONTEXT.md — this log preserves the alternatives considered.

**Date:** 2026-12-11
**Phase:** 24-social-posting
**Areas discussed:** Account login & tokens, Scheduling, Metadata template, Command & batch flow, Format check

---

## Account login & tokens

| Question | Options | Selected |
|----------|---------|----------|
| Whose developer app? | Bring your own / Built-in honeyclip app / Built-in, overridable | Bring your own |
| How to connect an account? | Browser login (loopback, paste fallback) / Paste a token | Browser login |
| Where do tokens live? | Locked-down file / OS keychain / Keychain, file fallback | Locked-down file |
| Accounts per platform? | One per platform / Named accounts | Named accounts |

**Notes:** First account logged in on a platform becomes the default; `--account` picks another.

---

## Scheduling

| Question | Options | Selected |
|----------|---------|----------|
| Approach | Mixed (YouTube native, local queue for TikTok/Instagram) / Local queue for all | Mixed |
| What runs the queue | OS scheduler runs `post queue run` / honeyclip registers a scheduler entry / Keep-running process | OS scheduler |
| Time format | Local time (plus ISO with offset) / Local or relative | Local time |
| Missed post time | Post late, warn / Skip it, report / Late within a limit | Post late, warn |

---

## Metadata template

| Question | Options | Selected |
|----------|---------|----------|
| Layout | Shared plus per-platform overrides / One shared set / Separate post file | Shared plus overrides |
| Placeholders | Analysis + basics / Basics only / Fixed text only | Analysis + basics |
| Tags | Adapt per platform / Separate lists | Adapt per platform |
| Default privacy | Private by default / Public by default / Must always be set | Private by default |

---

## Command & batch flow

| Question | Options | Selected |
|----------|---------|----------|
| Entry point | Command + batch step / Standalone only / Batch only | Command + batch step |
| Duplicates | Keep a post log / No tracking | Keep a post log |
| Safety | Dry run + confirm / Dry run only / Neither | Dry run + confirm |
| Failures | Keep going, retry / Stop at first failure | Keep going, retry |

---

## Format check (added by Claude after the four areas)

| Option | Description | Selected |
|--------|-------------|----------|
| Check and refuse | Check limits per platform, skip failing ones with a reason and hint, never re-encode | ✓ |
| Warn and upload anyway | Show the problem but post | |
| Auto-fix | Reframe or trim automatically | |

---

## Claude's Discretion

- Tokens/log/queue file names, formats and folder
- Loopback port strategy and per-platform OAuth details (PKCE where supported)
- Retry counts, backoff and chunk sizes
- Config key names for client IDs and secrets
- Mapping batch outputs to clip index, hook and chapter data

## Deferred Ideas

- honeyclip creating scheduler entries itself, or a daemon
- Auto-reframe/trim/re-encode to fit platform limits
- More platforms, analytics, editing or deleting published posts
- OS keychain token storage
