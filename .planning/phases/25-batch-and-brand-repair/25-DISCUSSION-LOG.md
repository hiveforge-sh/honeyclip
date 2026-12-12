# Phase 25: Batch and Brand Repair - Discussion Log

> **Audit trail only.** Do not use as input to planning, research, or execution agents.
> Decisions are captured in CONTEXT.md. This log keeps the alternatives that were considered.

**Date:** 2026-12-12
**Phase:** 25-batch-and-brand-repair
**Areas discussed:** Where brand is applied, Captions in batch, Broken template fields, Failures and resume

---

## Where brand is applied

| Question | Options | Selected |
|---|---|---|
| Where watermark/intro/outro are available | Batch only / Batch and single runs | Batch only |
| Missing brand file | Refuse before starting / Fail each file / Skip branding, warn | Refuse before starting |
| Order when both set | Watermark main clip only / Watermark everything | Watermark main clip only |
| Intro/outro format mismatch | Convert to match / Refuse with a message / You decide | Convert to match |

---

## Captions in batch

| Question | Options | Selected |
|---|---|---|
| Brand caption style in batch | Burn captions per file / Style only, no burning | Burn captions per file |
| Preset lists (template has tiktok, caption --style does not) | One shared preset list / Template uses caption's list | One shared preset list |
| Switch | Explicit enabled = true / On if style is set | Explicit enabled = true |
| Whisper unavailable | Refuse before starting / Skip captions, warn | Refuse before starting |

---

## Broken template fields

| Question | Options | Selected |
|---|---|---|
| noFaces / noTranscript | Make them work / Remove them | Make them work |
| When to validate | Check up front / Per file | Check up front |
| Old syntax (cut(), engage "50", outputFormat "mp4") | Accept both, warn on old / Strict, correct form only | Accept both, warn on old |
| Check-only mode | Yes: batch --check / No | Yes: batch --check |

---

## Failures and resume

| Question | Options | Selected |
|---|---|---|
| Retrying failed files | --resume retries them / Separate --retry-failed | --resume retries them |
| Exit code with failures | Exit 1 if any failed / Exit 1 only if all failed | Exit 1 if any failed |
| Posting with partial failures | Post the successes / Post nothing | Post the successes |
| Progress display | Overall bar with ETA / One line per worker / You decide | Overall bar with ETA |

---

## Claude's Discretion

- How the validator is structured: reuse the edit parser's validation so the two can't drift.
- Where the brand steps run (inside the worker or as a per-file post-step).
- The `--check` output layout.
- How intro/outro re-encoding is done.
- On resume with `--post`: consider all completed outputs and rely on the post log to skip anything already posted.

## Deferred Ideas

- `--watermark`, `--intro` and `--outro` on single-file edit runs.
- Live progress lines per worker.
