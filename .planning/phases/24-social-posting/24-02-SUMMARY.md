---
phase: 24-social-posting
plan: 02
subsystem: config
tags: [nim, config, toml, types]
requires: []
provides:
  - "src/social/types.nim shared vocabulary (Platform, Privacy, PostPayload, UploadOutcome, PostResult, TokenRecord, TokenResult, ClipFacts, OnPostId, parsers)"
  - "config.nim youtube/tiktok/instagram/post sections and resolvers"
affects: [24-04 onward]
key-files:
  created:
    - src/social/types.nim
    - tests/social/t_types.nim
    - tests/social/t_config_social.nim
  modified:
    - src/config.nim
key-decisions:
  - "Resolvers take platform as a lower-case string so config.nim stays independent of social/types"
  - "TikTok and Instagram redirect port defaults to 8976; YouTube to 0 (random loopback)"
requirements-completed: []
duration: ~15min
completed: 2026-12-11
---

# Phase 24 Plan 02: Config surface and shared types Summary

Added the shared social type module and env-first config resolvers (client credentials, redirects, token overrides, tokens file path, post data dir); old config files still load.

## Tasks

1. Task 1 (230df1a9): `src/social/types.nim` (std only) plus `tests/social/t_types.nim`.
2. Task 2 (6d54701c): YoutubeSection/TiktokSection/InstagramSection/PostSettingsSection, `resolveSocialClient`, `resolveRedirect`, `resolveTokenOverride`, `resolveInstagramApiVersion` (default v23.0), `resolveYoutubeCategory` (default 22), `socialTokensPath`, `resolvePostDataDir`; `tests/social/t_config_social.nim`.

## Verification

t_types, t_config_social and unit_voice (regression) pass. No resolved values are logged.

## Deviations from Plan

None. The tokens-path test uses the real configPath() rather than overriding APPDATA, since it only checks the relationship to configPath().

## Known Stubs

None.

## Self-Check: PASSED
