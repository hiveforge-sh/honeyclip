# Phase 24: Social Posting - Context

**Gathered:** 2026-12-11
**Status:** Ready for planning

<domain>
## Phase Boundary

Phase 24 adds a `honeyclip post` subcommand that uploads finished clips to YouTube, TikTok and Instagram Reels through each platform's official API (SOCIAL-01, SOCIAL-02, SOCIAL-03). It supports scheduling posts for a future date and time (SOCIAL-04) and fills the title, description and tags from a `[post]` section in the batch template (SOCIAL-05). A batch run can also post its outputs as its last step. This is the last phase of v2.0, and it works on the final output of the earlier phases.

Not in this phase: other platforms (X, Facebook Pages, LinkedIn, etc.), post analytics or engagement stats from the platforms, editing or deleting posts already published, thumbnails and custom covers beyond what the default upload provides, comment moderation, and a GUI.

</domain>

<decisions>
## Implementation Decisions

### Account login & tokens
- **D-01:** **Bring your own developer app.** The user registers an app on each platform (Google Cloud project with the YouTube Data API, TikTok for Developers app, Meta app) and gives honeyclip its client ID and secret through `config.toml` sections or env vars, using the existing env-first-then-TOML `resolve*` pattern in `src/config.nim`. honeyclip ships no client IDs or secrets. The README explains how to register each app.
- **D-02:** **Browser login.** `honeyclip post login <platform>` opens the system browser for the OAuth consent page, catches the redirect on a local loopback port, exchanges the code and saves the token. A paste-a-code fallback (print the URL, the user pastes back the code or the redirected URL) covers headless machines and any platform whose rules don't allow a loopback redirect. Tokens refresh automatically when the platform supports refresh tokens.
- **D-03:** **Tokens live in a locked-down file** in honeyclip's config folder (beside `config.toml`, from `configPath()`), readable only by the current user (0600 on Unix; owner-only ACL on Windows, best effort). Env vars can override a stored token, as with the ElevenLabs key. Tokens and secrets are never printed or logged, and never placed in URLs that get logged.
- **D-04:** **Named accounts.** `--account <name>` picks an account, so one install can post to several channels on the same platform. The first account logged in on a platform becomes that platform's default. Logging in again under an existing name replaces it. `honeyclip post logout <platform> [--account name]` and `honeyclip post accounts` list and remove accounts.

### Scheduling
- **D-05:** **Mixed scheduling.** YouTube: upload immediately as private with the API's scheduled publish time, so YouTube publishes it on time even if the PC is off. TikTok and Instagram (no scheduled-publish option in their posting APIs, to be confirmed by research): the post goes into a local queue and is uploaded at the scheduled time. If research finds native scheduling for TikTok or Instagram, prefer it, as for YouTube.
- **D-06:** **The OS scheduler runs the queue.** `honeyclip post queue run` posts everything due and exits. The user runs it from Windows Task Scheduler or cron (README shows both), or by hand. honeyclip never creates or edits system scheduler entries and has no daemon.
- **D-07:** **Time format:** `--at "YYYY-MM-DD HH:MM"`, read in the computer's local time zone. Full ISO 8601 with an offset is also accepted. A time in the past is an error for new posts.
- **D-08:** **Missed times post late.** If the queue runs after a post's time (PC was off), it posts right away and logs how late it was.

### Metadata template
- **D-09:** **Shared section plus per-platform overrides.** The batch template (`src/batch/templates.nim`, `BatchTemplate`) gains a `[post]` section with `title`, `description`, `tags` and `privacy`, plus optional `[post.youtube]`, `[post.tiktok]` and `[post.instagram]` blocks that override individual fields. `honeyclip post` can use a template with `--template <file>`, and CLI flags (`--title`, `--description`, `--tags`, `--privacy`) override the template.
- **D-10:** **Placeholders:** basic ones (`${VIDEO_TITLE}`, `${CLIP_INDEX}`, `${DATE}`, plus the filename) and results honeyclip already produces: the clip's hook text, chapter title and a transcript snippet. A placeholder with no data (e.g. no chapters were detected) becomes empty, with a warning; it never posts the literal `${...}`. Extends the existing `${VIDEO_TITLE}` convention in `src/cmds/meta.nim`.
- **D-11:** **One tags list, adapted per platform.** YouTube gets them in its tags field. TikTok and Instagram get them appended to the caption as `#hashtags`. A per-platform block can override this.
- **D-12:** **Private by default.** Visibility is private unless the template or `--privacy` says otherwise. When a platform forces private (an unaudited YouTube API project or TikTok app can only post private or self-only), honeyclip says so clearly in its output; it doesn't fail silently or pretend the post is public.

### Command & batch flow
- **D-13:** **Standalone command plus a batch step.** `honeyclip post <clip> --to youtube,tiktok,instagram` works on its own, and `honeyclip batch` can post its outputs with `--post` or `[post] enabled = true` in the template.
- **D-14:** **Post log.** A local log records file hash + platform + account → post ID and link, plus every queued post and its state. Posting the same clip to the same platform and account again is skipped unless `--force` is passed. `honeyclip post list` shows history and the queue. `honeyclip post queue cancel <id>` removes a queued post.
- **D-15:** **Dry run plus confirmation.** `--dry-run` prints exactly what each platform would receive (final title, caption, tags, privacy, time, account) without any network call. A real post asks y/n on a TTY and needs `--yes` when not on a TTY, the same pattern as the Phase 22 ElevenLabs cost check (`readAnswer` in `src/audio/elevenlabs.nim`). Queue runs from the OS scheduler carry the approval given at scheduling time, so they need no prompt.
- **D-16:** **Keep going and retry.** With several platforms, one failure doesn't stop the others. Brief network errors and rate limits are retried with backoff, and large files use each platform's resumable or chunked upload. The run ends with a per-platform result (link or error) and exits non-zero if any platform failed.
- **D-18:** **Instagram only posts when public is asked for.** Instagram's API has no private or unlisted Reels, so under the private default Instagram is skipped with a clear reason. It posts only when `--privacy public` is passed or the template sets public for Instagram (`[post.instagram] privacy = "public"` or a shared public setting). Decided 2026-12-11 after research.
- **D-19:** **Scheduling never makes a post public on its own.** A YouTube scheduled post (`--at`) is uploaded private and flips public at `publishAt`, so on YouTube `--at` requires an explicit public setting (`--privacy public` or the template); without it, YouTube is skipped with a clear reason, the same way as D-18. A queued TikTok post keeps the privacy it was given (a private post stays private when it publishes), so it needs no extra rule; Instagram already requires public (D-18). Decided 2026-12-11 after plan check.
- **D-17:** **Check limits before uploading.** Before any upload, the clip is checked against each platform's limits (duration, aspect ratio, file size, format). A platform it fails is skipped, with the reason and a hint (for example `honeyclip reframe` for vertical video). honeyclip never re-encodes, trims or reframes on its own.

### Claude's Discretion
- File names and formats for the tokens file, post log and queue (TOML or JSON), and whether the log and queue live in the config folder or the data folder beside the voices folder.
- The loopback port strategy (fixed vs random port) and the exact OAuth flow per platform (PKCE where supported), within D-02.
- Retry counts, backoff timing and chunk sizes.
- Exact config key names for client IDs and secrets, following the existing `[elevenlabs]` / `[voiceover]` style.
- How the batch step maps each batch output to its clip index, hook and chapter data for placeholders.

</decisions>

<canonical_refs>
## Canonical References

**Downstream agents MUST read these before planning or implementing.**

### Requirements & roadmap
- `.planning/ROADMAP.md` §"Phase 24: Social Posting": goal and 5 success criteria
- `.planning/REQUIREMENTS.md`: SOCIAL-01 to SOCIAL-05

### Prior-phase patterns to follow
- `.planning/phases/22-ai-audio-enhancement/22-CONTEXT.md`: cost-gate and confirmation rules (TTY prompt, `--yes`, non-TTY refusal) reused by D-15
- `.planning/phases/23-ai-voice-over/23-CONTEXT.md` and `23-REVIEW.md`: subcommand layout, provider seams, and the review findings to avoid repeating (URL allow-listing, path safety, one request per connection, clean error messages instead of stack traces)

### Codebase maps
- `.planning/codebase/INTEGRATIONS.md`: existing external API integrations (Gemini/Veo, ComfyUI, ElevenLabs, Piper)
- `.planning/codebase/ARCHITECTURE.md`, `.planning/codebase/CONVENTIONS.md`, `.planning/codebase/TESTING.md`

### External platform docs (researcher fetches current versions)
- YouTube Data API v3: `videos.insert` resumable upload, `status.privacyStatus`, `status.publishAt`, quota cost, and the private-only rule for unaudited API projects; OAuth 2.0 for installed apps (loopback redirect, PKCE)
- TikTok Content Posting API: Direct Post (`/v2/post/publish/video/init/`), chunked upload, `privacy_level` options from creator_info, the self-only rule for unaudited clients, and redirect URI rules for desktop apps
- Instagram Graph API content publishing: Reels containers (`media_type=REELS`), resumable upload vs `video_url`, `media_publish`, Business/Creator account plus linked Facebook Page requirement, publishing rate limits, and redirect URI rules for Meta login

</canonical_refs>

<code_context>
## Existing Code Insights

### Reusable Assets
- `src/http_client.nim`: `HttpClientLike` seam (get/post with `extraHeaders`, `postMultipart`), `MockHttpClient` for tests, `isAllowedBaseUrl` (https or exact loopback only). It has no PUT and no raw-body chunked upload yet; resumable uploads need new methods on the seam, and every test subclass (`QueueMock` in `tests/unit_broll.nim`, `PagedMock`/`LoopMock` in `tests/voice/t_tts.nim`) must match the new signatures (a Phase 23 lesson).
- `src/config.nim`: `configPath()`, `loadConfig()`, and env-first `resolve*Key` helpers; new `[youtube]`, `[tiktok]` and `[instagram]` (or `[post]`) sections go here.
- `src/audio/elevenlabs.nim` `readAnswer`: y/n prompt reused by D-15.
- `src/batch/templates.nim`: `BatchTemplate`, `loadTemplate`, TOML via `toml_serialization`; the `[post]` section is added here.
- `src/batch/runner.nim` `runBatch`: where the D-13 post step hooks in after outputs are written.
- `src/cmds/meta.nim`: existing `${VIDEO_TITLE}` placeholder and title/description handling.
- `src/analyze/hooks.nim` (`detectHook`), `src/analyze/chapters.nim`, `src/analyze/clips.nim`: data sources for the hook, chapter and transcript placeholders in D-10.
- `src/voice/catalog.nim`: atomic `.part` downloads, URL validation and checksum patterns (useful for safe file handling in the post log).
- `src/media.nim` / `src/av.nim`: stream info (duration, width, height, codec) for the D-17 limit check.

### Established Patterns
- Subcommands live in `src/cmds/<name>.nim` and are registered in `src/main.nim` and `src/cli.nim`.
- External services sit behind provider seams so unit tests never touch the network; E2E tests in `tests/test_*.py` use local mock HTTP servers (they must send `Connection: close`).
- Secrets come from env vars first, then `config.toml`; they are never logged.
- Errors print one clean `Error!` line with exit 1; usage errors exit 2.

### Integration Points
- New `src/cmds/post.nim` plus a `src/social/` module (per-platform clients, OAuth, token store, queue/log, metadata rendering, limit checks).
- An OAuth loopback listener needs a small local HTTP server; none exists yet (std `asynchttpserver` or a raw socket).
- `honeyclip.nimble` test task and `tests/test.py` need the new unit and E2E suites registered, as in Phase 23.

</code_context>

<specifics>
## Specific Ideas

- Nothing posts publicly by accident: private by default, a dry run, and a confirmation before each real post.
- Platform restrictions (unaudited apps forced to private, Instagram needing a Business/Creator account) must show up as clear messages, not mystery failures.
- The user's own Windows machine is the main target; scheduled TikTok/Instagram posts depend on Task Scheduler running `honeyclip post queue run`.

</specifics>

<deferred>
## Deferred Ideas

- honeyclip creating Task Scheduler or cron entries itself, or a background daemon (rejected for now in favour of D-06).
- Automatically reframing, trimming or re-encoding clips to fit a platform (D-17 only checks).
- More platforms (X, Facebook Pages, LinkedIn, Pinterest), post analytics, and editing or deleting published posts.
- OS keychain storage for tokens (D-03 uses a locked-down file).

</deferred>

---

*Phase: 24-social-posting*
*Context gathered: 2026-12-11*
