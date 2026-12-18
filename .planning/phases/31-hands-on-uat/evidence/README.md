# Phase 31 evidence convention

Small text evidence for 31-UAT.md lives here. Large media never does.

## Naming

`evidence/<ID>-<slug>.log`, for example `20-2-speed.log`, `26-3-windows-cuda.log`, `26-3-linux.log`.
The build stamp is `00-build.log`.

## Header

Every log begins with these lines, then the captured output, then the exit line:

```
# item: <ID>
# date: <ISO date>
# build: <short sha>
# host: Windows | WSL <distro>
# command: <exact command>
<captured output>
# exit: <code>
```

## Rules

- Large media (clips, proxies, renders) stays in `build/uat31/` (gitignored) and is only referenced by path from the log.
- Run `python .planning/phases/31-hands-on-uat/check_uat.py --scrub <log>` before every commit of a log. It rewrites personal paths to `%USERPROFILE%` and fails if a secret pattern remains.
- Never paste keys, tokens, client secrets or OAuth codes. Secrets are never auto-redacted: if a scan finds one, fix the run and regenerate the log.
- Keys come from environment variables only.
- Social runs use a throwaway config dir so real tokens are never touched.
- `check_uat.py` scans this folder on every run.
