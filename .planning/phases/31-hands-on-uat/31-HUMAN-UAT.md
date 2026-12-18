---
status: partial
phase: 31-hands-on-uat
source: [31-VERIFICATION.md]
started: 2026-12-18T18:34:38Z
updated: 2026-12-18T18:34:38Z
---

## Current Test

[awaiting human testing]

## Tests

### 1. 24-1 Live post, platform test account (handoff-live.cmd 24-1)
expected: real post lands on the test/self-only account as described in 31-UAT.md; dry run first
result: [pending]

### 2. 24-2 Real private upload (handoff-live.cmd 24-2)
expected: private upload succeeds; dry run already passed
result: [pending]

### 3. 24-3 Live post (handoff-live.cmd 24-3)
expected: post succeeds as described in 31-UAT.md
result: [pending]

### 4. 24-4 Live post (handoff-live.cmd 24-4)
expected: post succeeds as described in 31-UAT.md
result: [pending]

### 5. 24-5 Live post (handoff-live.cmd 24-5)
expected: post succeeds as described in 31-UAT.md
result: [pending]

### 6. 24-6 Live post, optional (handoff-live.cmd 24-6)
expected: post succeeds as described in 31-UAT.md
result: [pending]

### 7. 24-7 Live post (handoff-live.cmd 24-7)
expected: post succeeds as described in 31-UAT.md
result: [pending]

### 8. 24-8 Instagram Reel (handoff-live.cmd 24-8)
expected: Reel publishes; delete it straight away (public)
result: [pending]

### 9. 24-14 Live check, then handoff-live.cmd cleanup
expected: as described in 31-UAT.md; cleanup removes the throwaway config
result: [pending]

### 10. 26-1 Mac build and run, incl. 20-4 VideoToolbox proxy (handoff-mac.sh)
expected: builds and runs on macOS; preview proxy uses VideoToolbox
result: [pending]

### 11. 26-2 Mac check (handoff-mac.sh)
expected: as described in 26-HUMAN-UAT.md
result: [pending]

### 12. 21-3 B-roll on a real talking clip (run-21-3-broll.cmd "<clip>")
expected: insertion points found at natural pauses; if none on real speech, F-03 becomes a blocker
result: [pending]

## Summary

total: 12
passed: 0
issues: 0
pending: 12
skipped: 0
blocked: 0

## Gaps
