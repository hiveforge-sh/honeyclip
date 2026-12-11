# Phase 24: Social Posting - Research

**Researched:** 2026-12-11 (all platform docs fetched on this date)
**Domain:** OAuth 2.0 desktop login + resumable video upload to YouTube / TikTok / Instagram from a Nim 2.2 CLI
**Confidence:** MEDIUM-HIGH (YouTube and TikTok HIGH from official docs; Instagram MEDIUM because Meta docs conflict on resumable upload and login path)

<user_constraints>
## User Constraints (from CONTEXT.md)

### Locked Decisions
- **D-01:** Bring your own developer app. User registers an app on each platform (Google Cloud project with YouTube Data API, TikTok for Developers app, Meta app) and supplies client ID and secret via `config.toml` sections or env vars, using the existing env-first-then-TOML `resolve*` pattern in `src/config.nim`. honeyclip ships no client IDs or secrets. README explains how to register each app.
- **D-02:** Browser login. `honeyclip post login <platform>` opens the system browser for consent, catches the redirect on a local loopback port, exchanges the code, saves the token. A paste-a-code fallback (print the URL, user pastes back the code or the redirected URL) covers headless machines and any platform whose rules don't allow a loopback redirect. Tokens refresh automatically when the platform supports refresh tokens.
- **D-03:** Tokens live in a locked-down file in honeyclip's config folder (beside `config.toml`, from `configPath()`), readable only by the current user (0600 on Unix; owner-only ACL on Windows, best effort). Env vars can override a stored token, as with the ElevenLabs key. Tokens and secrets are never printed or logged, and never placed in URLs that get logged.
- **D-04:** Named accounts. `--account <name>` picks an account. First account logged in on a platform becomes that platform's default. Logging in again under an existing name replaces it. `honeyclip post logout <platform> [--account name]` and `honeyclip post accounts` list and remove accounts.
- **D-05:** Mixed scheduling. YouTube: upload immediately as private with the API's scheduled publish time. TikTok and Instagram (no scheduled-publish option, to be confirmed by research): local queue, uploaded at the scheduled time. If research finds native scheduling for TikTok or Instagram, prefer it.
- **D-06:** The OS scheduler runs the queue. `honeyclip post queue run` posts everything due and exits. README shows Task Scheduler and cron. honeyclip never creates or edits system scheduler entries and has no daemon.
- **D-07:** `--at "YYYY-MM-DD HH:MM"` in the computer's local time zone. Full ISO 8601 with an offset also accepted. A time in the past is an error for new posts.
- **D-08:** Missed times post late. If the queue runs after a post's time, it posts right away and logs how late it was.
- **D-09:** Batch template gains a `[post]` section with `title`, `description`, `tags`, `privacy`, plus optional `[post.youtube]`, `[post.tiktok]`, `[post.instagram]` override blocks. `honeyclip post` can use a template with `--template <file>`; CLI flags (`--title`, `--description`, `--tags`, `--privacy`) override the template.
- **D-10:** Placeholders: `${VIDEO_TITLE}`, `${CLIP_INDEX}`, `${DATE}`, filename, plus hook text, chapter title, transcript snippet. A placeholder with no data becomes empty with a warning; never post a literal `${...}`.
- **D-11:** One tags list, adapted per platform. YouTube tags field. TikTok and Instagram: appended to the caption as `#hashtags`. A per-platform block can override.
- **D-12:** Private by default. When a platform forces private (unaudited YouTube/TikTok), say so clearly in output; never fail silently or pretend the post is public.
- **D-13:** Standalone `honeyclip post <clip> --to youtube,tiktok,instagram` plus a batch step (`honeyclip batch --post` or `[post] enabled = true`).
- **D-14:** Post log: file hash + platform + account -> post ID and link, plus every queued post and its state. Same clip to same platform/account is skipped unless `--force`. `honeyclip post list` shows history and queue. `honeyclip post queue cancel <id>`.
- **D-15:** `--dry-run` prints exactly what each platform would receive with no network call. A real post asks y/n on a TTY and needs `--yes` when not on a TTY (`readAnswer` pattern). Queue runs carry the approval given at scheduling time.
- **D-16:** Keep going and retry. One platform failing doesn't stop the others. Brief network errors and rate limits retried with backoff; large files use resumable/chunked upload. Per-platform result; exit non-zero if any platform failed.
- **D-17:** Check limits before uploading (duration, aspect, size, format). Failing platform is skipped with reason and hint (e.g. `honeyclip reframe`). Never re-encode/trim/reframe.

### Claude's Discretion
- File names and formats for the tokens file, post log and queue (TOML or JSON), and whether log and queue live in the config folder or the data folder beside the voices folder.
- Loopback port strategy (fixed vs random) and exact OAuth flow per platform (PKCE where supported), within D-02.
- Retry counts, backoff timing, chunk sizes.
- Exact config key names for client IDs and secrets, following the `[elevenlabs]` / `[voiceover]` style.
- How the batch step maps each batch output to its clip index, hook and chapter data for placeholders.

### Deferred Ideas (OUT OF SCOPE)
- honeyclip creating Task Scheduler/cron entries itself, or a background daemon.
- Automatically reframing, trimming or re-encoding clips to fit a platform.
- More platforms (X, Facebook Pages, LinkedIn, Pinterest), post analytics, editing or deleting published posts.
- OS keychain storage for tokens.
</user_constraints>

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| SOCIAL-01 | Upload clips to YouTube via API | YouTube resumable protocol, `youtube.upload` scope, Google loopback+PKCE flow (sections Standard Stack, Pattern 1/2) |
| SOCIAL-02 | Upload clips to TikTok via API | Direct Post init + FILE_UPLOAD chunks + status poll; TikTok OAuth (hex PKCE, loopback allowed) |
| SOCIAL-03 | Upload clips to Instagram Reels via API | Container (REELS) + rupload resumable + status poll + media_publish; Facebook Login path recommended |
| SOCIAL-04 | Schedule posts for future publishing | YouTube native `publishAt`; TikTok/Instagram have NO native scheduling -> local queue + `post queue run` |
| SOCIAL-05 | Upload includes metadata from template | `[post]` TOML section, placeholder renderer, per-platform caps (YT title 100/desc 5000/tags 500; TikTok caption 2200; IG caption 2200 + 30 hashtags) |
</phase_requirements>

## Summary

All three platforms support a desktop-friendly OAuth 2.0 authorization-code flow with a loopback redirect, and all three need a resumable/chunked binary upload that the current `HttpClientLike` seam cannot express (no PUT, no response headers). The seam needs ONE new generic base method (`request`, returning status, body and headers, with redirect-following disabled). Adding it as a new base method does not break the existing mocks (QueueMock, PagedMock, LoopMock) because they only need to override methods they call; do NOT change existing signatures.

Three findings change CONTEXT.md's assumptions:
1. **YouTube no longer locks unverified projects to private.** The revision history (entry dated Nov 2, 2026) reverses the Jul 2020 rule, and the `videos` resource doc now says unverified projects are not restricted. D-12's "forced private" messaging still applies to TikTok (hard rule) but for YouTube it should only be informational/defensive (handle the case where the API still returns private). Upload quota is now a separate bucket of 100 uploads/day per project.
2. **TikTok and Instagram have no native scheduling**, confirmed in the official docs. Local queue (D-05/D-06) is correct. Instagram's own doc tells scheduling apps to enforce the rate limit themselves.
3. **Instagram resumable upload is documented only for the Facebook Login (for Business) path** (`graph.facebook.com` + `rupload.facebook.com`). `video_url` needs a public URL which a CLI user does not have. So the Instagram client must use the Facebook Login path, which requires the IG professional account to be linked to a Facebook Page. The Instagram-Login path (`graph.instagram.com`, no Page needed) has no documented resumable upload; carry as UAT/open item.

Also critical: **the current honeyclip build does not enable `-d:ssl`** (see Pitfall 1). A test program built without it fails with "SSL support is not available" on any https URL; the existing `honeyclip.exe` contains no libssl references. Every social API is https-only, so adding `-d:ssl` to the nimble `make`/`test` tasks is a Wave 0 task. Verified on this machine: with `-d:ssl` the stdlib client reaches `oauth2.googleapis.com` using the system OpenSSL DLL.

**Primary recommendation:** Add `-d:ssl` to builds; add one `request` method (with headers, no redirects) to `HttpClientLike`; implement a `src/social/` package of platform clients behind a small `SocialProvider` seam with base URLs overridable by env vars for mock servers; use std-only OAuth plumbing (blocking loopback socket, `std/sysrand`, `checksums/sha2`, `std/base64`); store state as JSON (tokens in config dir 0600, log+queue in data dir).

## Architectural Responsibility Map

| Capability | Primary Tier | Secondary Tier | Rationale |
|------------|-------------|----------------|-----------|
| OAuth login, token refresh, token store | CLI process (`src/social/oauth.nim`, `tokens.nim`) | Platform auth servers | No server; the CLI is the public client |
| Loopback redirect capture | CLI process (blocking socket on 127.0.0.1) | System browser | Browser delivers `code` to the CLI |
| Resumable/chunked upload | Platform client modules | `HttpClientLike` seam | One module per platform owns protocol quirks; seam owns transport |
| Scheduling (YouTube) | Platform (`publishAt`) | — | Platform publishes even if PC is off |
| Scheduling (TikTok/IG) | Local queue file + OS scheduler | `post queue run` | No platform support |
| Metadata templating | Pure functions (`src/social/metadata.nim`) | `BatchTemplate` TOML | Deterministic, unit-testable |
| Limit checks (D-17) | Pure function over `MediaInfo` | `src/media.nim` probe | Runs before any network call |
| Post log / dedupe | JSON file + file-hash | — | D-14 |

## Standard Stack

### Core (all already available; no new packages needed)
| Library | Version | Purpose | Why |
|---------|---------|---------|-----|
| `std/httpclient` (Nim 2.2.2) | stdlib | HTTPS requests (needs `-d:ssl`) | Already behind `HttpClientLike` |
| `std/net`, `std/nativesockets` (`selectRead`) | stdlib | Loopback listener with accept timeout | No asyncdispatch needed; one callback per login [VERIFIED: nativesockets.nim:810 `selectRead*`] |
| `std/browsers` `openDefaultBrowser` | stdlib | Open consent page | Cross-platform [VERIFIED: browsers.nim:63] |
| `std/sysrand` `urandom` | stdlib | CSPRNG for `state` + PKCE verifier | Do not use `std/random` [VERIFIED: sysrand.nim:317] |
| `checksums/sha2` | checksums 0.2.1 (already a dependency) | SHA-256 for PKCE challenge and file hash | Already in `honeyclip.nimble` (`requires "checksums"`); `initSha_256`/`update`/`digest` are public [VERIFIED: ~/.nimble/pkgs2/checksums-0.2.1/checksums/sha2.nim:445-472] |
| `std/base64` `encode(…, safe=true)` | stdlib | base64url; strip trailing `=` | [VERIFIED: base64.nim:138] |
| `std/json` | stdlib | tokens.json, post-log.json, post-queue.json, API bodies | Simple, mutable, no extra dependency |
| `toml_serialization` | existing | `[post]` template section and `[youtube]/[tiktok]/[instagram]` config sections | Same as `BatchTemplate` and `HoneyclipConfig` |
| `std/times` | stdlib | Local-time parse, UTC format | see Code Examples |
| `std/osproc` | stdlib | `icacls` on Windows (args array, no shell) | D-03 best effort |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| Blocking socket listener | `std/asynchttpserver` | Needs async runtime; more code, no benefit for one request |
| JSON state files | TOML state files | toml_serialization write support is heavier for dynamic maps; JSON is fine since users don't hand-edit |
| New package for OAuth | none | Package Legitimacy Gate: no new external packages recommended |

**Installation:** none. Add `-d:ssl` to every `nim c` line in `honeyclip.nimble` (`make`, `windows`, `test`, coverage tasks).

## Package Legitimacy Audit

No new external packages are recommended; `checksums` is already a declared dependency (existing, installed as 0.2.1). slopcheck not run (nothing to check).

| Package | Registry | Age | Downloads | Source Repo | slopcheck | Disposition |
|---------|----------|-----|-----------|-------------|-----------|-------------|
| checksums | nimble | existing dependency | — | github.com/nim-lang/checksums | n/a (pre-existing) | Approved (existing) |

**Packages removed due to slopcheck [SLOP]:** none. **Packages flagged [SUS]:** none.

## Architecture Patterns

### System Architecture Diagram

```
honeyclip post <clip> --to yt,tt,ig [--at T] [--template f]
        |
   cli parse (src/cmds/post.nim)  --> subcommands: login|logout|accounts|list|queue run|queue cancel
        |
   media probe (src/media.nim) --> limits check per platform (D-17) --skip+hint--> result table
        |
   metadata render ([post] + [post.<plat>] + CLI flags + placeholders) --> per-platform payload
        |
   dedupe via post-log (sha256(file)+platform+account)  --skip unless --force
        |
   --dry-run? --> print payloads, exit 0 (no network)
        |
   confirm y/n (TTY) or --yes (non-TTY)
        |
   per platform (independent, failures isolated):
     token store --> expired? --> refresh (platform token endpoint) --> persist rotated token ATOMICALLY
        |
     YouTube:  POST upload?uploadType=resumable (metadata, publishAt if --at) -> Location
               PUT chunks (Content-Range) -> 308 ... -> 200/201 {id}
     TikTok:   POST creator_info/query -> POST video/init (FILE_UPLOAD) -> upload_url
               PUT chunks -> 206 ... -> 201 ; POST status/fetch poll -> PUBLISH_COMPLETE
     Instagram:POST {ig-id}/media (REELS, upload_type=resumable) -> id + uri
               POST rupload (whole file, offset/file_size headers) ; GET status_code poll -> FINISHED
               POST {ig-id}/media_publish -> media id
        |
   --at and platform is TikTok/IG? --> write queue entry (no upload now) ; YouTube --> publishAt
        |
   post-log write (id, link, state) ; summary table ; exit 1 if any failed

honeyclip post queue run  (Task Scheduler/cron): lock -> for each due entry (late ok, D-08) -> same upload path -> log
```

### Recommended Project Structure
```
src/social/
  types.nim        # Platform enum, PostRequest, PostResult, SocialError
  oauth.nim        # PKCE, state, loopback listener, paste fallback, code exchange, refresh
  tokens.nim       # tokens.json read/write, owner-only perms, env override, atomic save
  limits.nim       # D-17 pure check against platform limit table
  metadata.nim     # placeholder render, per-platform caption/tags adaptation, length caps
  schedule.nim     # --at parse (local/ISO), UTC conversion, past-time check
  store.nim        # post-log + post-queue JSON, lock file, file hash
  youtube.nim  tiktok.nim  instagram.nim   # protocol clients (take HttpClientLike + token)
  runner.nim       # orchestrate: check -> render -> dedupe -> confirm -> post -> log
src/cmds/post.nim  # arg parsing + subcommands
```
Config: add `[youtube]`, `[tiktok]`, `[instagram]` sections to `HoneyclipConfig` (`clientId`, `clientSecret`, optional `redirectUri`/`redirectPort`, instagram `apiVersion`), with env vars `HONEYCLIP_YOUTUBE_CLIENT_ID/SECRET`, `HONEYCLIP_TIKTOK_CLIENT_KEY/SECRET`, `HONEYCLIP_INSTAGRAM_APP_ID/SECRET`, plus token overrides (e.g. `HONEYCLIP_YOUTUBE_TOKEN`). Base URL env overrides for mocks: `HONEYCLIP_YOUTUBE_URL`, `HONEYCLIP_YOUTUBE_AUTH_URL`, `HONEYCLIP_TIKTOK_URL`, `HONEYCLIP_INSTAGRAM_URL`, `HONEYCLIP_INSTAGRAM_UPLOAD_URL` (validated by `isAllowedBaseUrl`).

State location (discretion, recommended): tokens.json beside `config.toml` (`configPath()` dir); `post-log.json` and `post-queue.json` in the data dir (`%LOCALAPPDATA%/honeyclip/post/` or `$XDG_DATA_HOME/honeyclip/post/`, mirror `resolveVoicesDir`).

### Pattern 1: Seam extension (one new method, headers returned, no redirects)
```nim
type
  HttpResponseEx* = tuple[statusCode: int, body: string,
                          headers: seq[tuple[key, val: string]]]

method request*(c: HttpClientLike, meth, url: string, body: string,
                extraHeaders: openArray[tuple[key, val: string]] = @[]
               ): HttpResponseEx {.base.} =
  raise newException(CatchableError, "abstract")
```
- `RealHttpClient.request` must use a client created with `maxRedirects = 0` (see Pitfall 2) and keep the existing "Connection: close, clear headers, close socket in finally" discipline. Use `HttpMethod` mapping for PUT/POST/GET. Give uploads their own timeout (e.g. 300 s) via `newRealHttpClient(timeoutMs)`.
- `MockHttpClient.request`: record (meth,url,body,headers), look up by (meth, urlSubstring); extend `register` with optional response headers (new proc `registerEx`) and, for chunk tests, a queue of responses per key (mirror `QueueMock`).
- Keep `get/post/postMultipart` signatures untouched. Existing subclasses compile unchanged. Still grep all `HttpClientLike` subclasses (`QueueMock`, `PagedMock`, `LoopMock`) after the change as a regression check.
- Form-encoded token calls use the existing `post(url, body, contentType="application/x-www-form-urlencoded")`; JSON calls use `post`. Only uploads, status queries needing headers, and anything reading `Location`/`Range` use `request`.

### Pattern 2: OAuth loopback (blocking, single request)
1. `urandom(32)` -> `state` (base64url) and PKCE `verifier` (43-128 chars from unreserved set; base64url of 32 bytes = 43 chars).
2. Bind `newSocket()` to `127.0.0.1` with port 0 (Google) or the configured fixed port (TikTok/Meta); `getLocalAddr` for the actual port; `listen(1)`.
3. Build authorize URL, call `openDefaultBrowser(url)` AND print the URL (headless/paste fallback). Never put client secret in the URL.
4. Loop: `selectRead([sock.getFd], 1000)` until deadline (5 min); `accept`; read request line + headers (cap 8 KiB, 5 s read timeout); only accept `GET <path>` where path matches; ignore `/favicon.ico` and other paths with a 404; verify `state` equals expected (constant-time compare helper); respond `HTTP/1.1 200` with a tiny HTML page, `Connection: close`, `Content-Length`; close; return `code`. Do not echo the query string anywhere.
5. Paste fallback (`--no-browser` or listener failure or user presses Enter): prompt "Paste the full redirected URL or the code"; parse `code` and `state` from a pasted URL (verify state) or accept a bare code (no state available; document).
6. Exchange `code` (+ `code_verifier`, `redirect_uri`) at the token endpoint via `post` form-encoded. Persist atomically.

Platform parameters:

| | YouTube (Google) | TikTok | Instagram (Facebook Login) |
|---|---|---|---|
| Authorize | `https://accounts.google.com/o/oauth2/v2/auth` | `https://www.tiktok.com/v2/auth/authorize/` | `https://www.facebook.com/{ver}/dialog/oauth` [ASSUMED] |
| Client id param | `client_id` | **`client_key`** | `client_id` |
| Scope | `https://www.googleapis.com/auth/youtube.upload` | `video.publish` (comma-separated; add `user.info.basic` if desired) | `instagram_basic,instagram_content_publish,pages_show_list,pages_read_engagement` [ASSUMED list; confirm in UAT] |
| Extra | `access_type=offline`, `prompt=consent` (ensure refresh token) [ASSUMED], `code_challenge_method=S256` | `code_challenge_method=S256`, `state` | `state` |
| PKCE | S256, **base64url** | S256, **hex-encoded SHA-256** (docs say so explicitly) | none documented; rely on `state` |
| Redirect | `http://127.0.0.1:<random port>` (any port, no pre-registration for Desktop client type) | `http://127.0.0.1:<port>/callback/` or `localhost`; must be registered, must include a port; wildcard port `127.0.0.1:*` allowed | must exactly match a registered URI; https typical; localhost http allowed for dev-mode apps [ASSUMED] |
| Token endpoint | `https://oauth2.googleapis.com/token` | `https://open.tiktokapis.com/v2/oauth/token/` [ASSUMED path; page not retrievable, confirm in UAT] | `https://graph.facebook.com/{ver}/oauth/access_token` [ASSUMED] |
| Access token life | ~1 h; refresh with `grant_type=refresh_token` | **2 h**; refresh token **180 days and ROTATES on each refresh** | short-lived -> exchange for long-lived (~60 days) via `fb_exchange_token` [ASSUMED]; no refresh token, re-exchange before expiry or re-login |

### Pattern 3: YouTube resumable upload (HIGH, official)
- Initiate: `POST https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status` with headers `Authorization: Bearer`, `Content-Type: application/json; charset=UTF-8`, `X-Upload-Content-Length: <bytes>`, `X-Upload-Content-Type: video/mp4`; body = Video resource. Success `200` with session URI in `Location`.
- Upload: `PUT <Location>` with `Content-Range: bytes first-last/total`. Chunk size must be a multiple of 256 KiB except the last (recommend 8 MiB = 32 x 256 KiB). Intermediate chunks return `308` (with `Range: bytes=0-N`); final returns `200/201` with video resource.
- Resume: empty `PUT` with `Content-Length: 0`, `Content-Range: bytes */TOTAL`; read `Range` header; continue at `last+1`. Retry on 500/502/503/504 and network errors with exponential backoff (max ~8-10); `404` on session URI = start over; other 4xx permanent.
- Metadata: `snippet{title<=100 (no < >), description<=5000, tags (total<=500 chars; API silently drops invalid), categoryId (recommend "22" default [ASSUMED]) }`, `status{privacyStatus, publishAt (RFC 3339 UTC), selfDeclaredMadeForKids=false (explicit default [ASSUMED])}`.
- `publishAt` rules [CITED: developers.google.com/youtube/v3/docs/videos]: only valid when `privacyStatus = private` and never published; past time publishes immediately. So `--at` => force `private` + `publishAt`; the video becomes PUBLIC at that time regardless of the template's `privacy` (unlisted + scheduled is not expressible). Dry-run output must say so.
- Quota [CITED: developers.google.com/youtube/v3/docs/videos/insert, determine_quota_cost]: `videos.insert` in a dedicated bucket, default 100 uploads/day and 100/min per project; resets midnight Pacific. `403 quotaExceeded`/`uploadLimitExceeded` -> clear message, do not retry.
- Shorts [CITED: support.google.com/youtube/answer/15424877]: <= 3 minutes AND square or vertical frame; no API flag, classification is automatic. Landscape or > 3 min uploads are normal videos. D-17 should WARN (not skip) for YouTube when not Shorts-eligible, since YouTube accepts any video up to 256 GiB.
- Scope `youtube.upload` is sufficient. Google testing-mode (External user type, publishing status Testing) refresh tokens expire after 7 days [MEDIUM: Google forum threads + production-readiness doc]. README guidance: set the OAuth consent screen to "In production" (unverified is acceptable for a personal app; shows a warning screen). On `invalid_grant` print "run `honeyclip post login youtube`".
- Google Desktop client: docs list `client_secret` as optional in code and refresh requests, yet Google issues a secret for Desktop clients and in practice token calls often require it [ASSUMED]. Send it when configured; do not require it.

### Pattern 4: TikTok Direct Post (HIGH, official)
1. `POST https://open.tiktokapis.com/v2/post/publish/creator_info/query/` (Bearer; 20 req/min/token). Read `privacy_level_options`, `max_video_post_duration_sec`, `comment_disabled`, `duet_disabled`, `stitch_disabled`. Error codes come with HTTP 200 and `error.code != "ok"` (`spam_risk_too_many_posts` = daily cap, `reached_active_user_cap`). Always check `error.code`, not only HTTP status.
2. `POST https://open.tiktokapis.com/v2/post/publish/video/init/` (scope `video.publish`; 6 req/min/token): `post_info{title (<=2200 UTF-16 units; hashtags parsed from it), privacy_level (must be in creator options), disable_comment/duet/stitch, video_cover_timestamp_ms}`, `source_info{source:"FILE_UPLOAD", video_size, chunk_size, total_chunk_count}`. Returns `publish_id` and `upload_url` (valid 1 h).
3. Chunking [CITED: content-posting-api-media-transfer-guide]: chunks 5-64 MiB, final chunk may be up to 128 MiB, `total_chunk_count = floor(video_size / chunk_size)` (1..1000); `< 5 MiB` -> single chunk; PUT each in order with `Content-Type: video/mp4`, `Content-Length`, `Content-Range: bytes first-last/total`. `206` more expected, `201` complete, `416` range mismatch, `403` url expired, `5xx` retry chunk. Recommend `chunk_size = 16 MiB`; last chunk = remainder merged into final (size = chunk_size + remainder).
4. Poll `POST /v2/post/publish/status/fetch/` `{publish_id}` (30/min) until `PUBLISH_COMPLETE` or `FAILED` (fail_reason e.g. `duration_check_failed`, `file_format_check_failed`, `frame_rate_check_failed`, `picture_size_check_failed`, `spam_risk_*`). Poll every 5 s up to ~5 min. `publicaly_available_post_id` (sic) appears only after moderation, may be empty -> link unknown; report "published, link pending".
5. Unaudited clients [CITED: content-sharing-guidelines, get-started]: all posts SELF_ONLY, posting account must be private, max 5 users per 24 h; error `unaudited_client_can_only_post_to_private_accounts`. honeyclip must pick `SELF_ONLY` when creator options include it and the request is private, and map that error to a clear D-12 message. Any non-private request from an unaudited app will fail; surface "TikTok app not audited: only SELF_ONLY posts allowed".
6. Limits [CITED]: MP4/WebM/MOV, H.264 (recommended)/H.265/VP8/VP9, 23-60 fps, 360-4096 px each side, <= 4 GB, duration <= `max_video_post_duration_sec` (up to 10 min via API). Creator ~15 API posts/day.
7. Scheduling: no parameter exists on init (verified on reference page). Use local queue.
8. TikTok's content-sharing UX rules (user-chosen privacy with no default, disclosure toggles, music consent declaration) apply to an audit, not to a private BYO personal app; do not build UI for them. Note in README that a public-posting tool would need audit and these UX steps. Optional stretch (not required): inbox/draft upload (`video.upload` scope) to let the user finish publicly in-app [ASSUMED endpoint `/v2/post/publish/inbox/video/init/`]; the status doc confirms the `SEND_TO_USER_INBOX` state exists.
9. Refresh token rotates: persist the new refresh token BEFORE using the new access token; hold the store lock across refresh so concurrent `post` + `queue run` don't clobber each other.

### Pattern 5: Instagram Reels (MEDIUM)
- Recommended path: **Facebook Login** (`graph.facebook.com`, resumable via `rupload.facebook.com`), the only path where Meta documents resumable [CITED: instagram-platform/content-publishing/resumable-uploads — "Only for apps that have implemented Facebook Login for Business"]. Requires an IG professional (Business/Creator) account linked to a Facebook Page the user can manage; if the Page requires Page Publishing Authorization it must be complete [CITED: ig-user/media]. Instagram-Login path (`graph.instagram.com`, no Page) exists with scope `instagram_business_content_publish` but only `video_url` (public URL) is documented -> unusable for a local file; carry as open question.
- Flow: (a) `GET /me/accounts?fields=instagram_business_account` -> IG user id (store with account) [ASSUMED]; (b) `POST /{ig-id}/media` JSON `{media_type:"REELS", upload_type:"resumable", caption, share_to_feed:true}` with `Authorization: Bearer` -> `{id, uri}`; (c) `POST https://rupload.facebook.com/ig-api-upload/{ver}/{container-id}` with `Authorization: OAuth <token>`, `offset: 0`, `file_size: <bytes>`, body = file bytes -> `{"success":true}` (resume: `GET /{container}?fields=id,status,status_code,video_status`, read `video_status.uploading_phase.bytes_transferred`, resend from that `offset`); (d) poll `GET /{container}?fields=status_code` (docs: once a minute up to 5 min; use ~10 s intervals up to 5-10 min for responsiveness, honor `ERROR` + message); (e) `POST /{ig-id}/media_publish` `{creation_id}` -> media id; (f) permalink `GET /{media-id}?fields=permalink`.
- Container expires after 24 h (`EXPIRED`); so for queue entries create the container at run time, never at scheduling time.
- Limits [CITED: ig-user/media]: MOV/MP4, H.264/HEVC, progressive, closed GOP, 4:2:0, AAC <= 48 kHz, 23-60 fps, width <= 1920, aspect 0.01:1 to 10:1 (9:16 recommended), video <= 25 Mbps, 3 s to 15 min, <= 300 MB, no edit lists, moov atom at front. Caption <= 2200 chars, <= 30 hashtags, <= 20 mentions. 100 API-published posts per rolling 24 h (docs conflict: carousel section says 50; check `GET /{ig-id}/content_publishing_limit` before publishing and use its answer), 400 containers per 24 h.
- No scheduling (`scheduled_publish_time` not documented for IG user media) -> local queue.
- Token: long-lived user token ~60 days; no refresh token. Store `expiresAt`; refresh by re-exchanging (`fb_exchange_token`) when < 7 days remain [ASSUMED]; warn at `post accounts` when < 7 days left; on expiry print "run `honeyclip post login instagram`". Send `client_secret` in POST form bodies, not GET query strings (D-03; Graph accepts POST form for `oauth/access_token` [ASSUMED]).
- Dev-mode Meta apps can publish to accounts that hold a role on the app without App Review (Standard access, own accounts) [CITED: business-login page "Standard Access is enough if you own or manage the accounts"; Dev/Live mode detail not in docs -> UAT]. Pin a Graph API version in config (`apiVersion`, default recent, e.g. `v23.0` [ASSUMED]; verify current in UAT).
- Privacy: Instagram Reels have no private option. `--privacy` is ignored for IG; the dry-run and result must state "Instagram posts are always public" and the confirmation prompt must show that (D-12 spirit). Treat a private request to IG as: warn clearly and require explicit `--yes`/prompt acknowledgement; do not silently publish publicly. Planner decision: default D-12 "private" cannot be honored on IG; recommend the post is SKIPPED with message unless the user passes `--privacy public` explicitly (or template says public). [ASSUMED design choice -> confirm with user, see Open Questions]

### Anti-Patterns to Avoid
- **Following redirects on uploads/OAuth** (308 is a Google/TikTok "resume incomplete", not a redirect). Also never forward `Authorization` across redirects.
- **Logging request URLs/bodies from the real client** (tokens, `code`, secrets). Log only platform, status code and `error.code`.
- **Reading a whole video into memory.** Read chunk by chunk (`open` + `setFilePos` + `readBuffer`); IG rupload (<= 300 MB) is the only whole-file send, acceptable once but prefer chunk-sized reads per resume.
- **Creating Instagram containers before the scheduled time.**
- **Trusting HTTP status for TikTok.** Check `error.code`.
- **Using `std/random` for `state`/verifier.**
- **Treating a bare pasted code as proof of `state`** (document the weaker check).

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| SHA-256 | custom hash | `checksums/sha2` | existing dependency |
| base64url | manual alphabet | `std/base64.encode(safe=true)` + strip `=` | tested |
| Randomness | `std/random` | `std/sysrand.urandom` | CSPRNG |
| URL query parse/encode | string splitting | `std/uri` (`decodeQuery`, `encodeQuery`) | percent-decoding edge cases |
| Time zone math | manual offsets | `std/times` `parse(..., local())`, `utc()` | DST |
| Atomic file write | direct write | write `.tmp` (perms set first) then `moveFile` | crash safety, as `catalog.nim` |
| Browser launch | `start`/`xdg-open` shell | `std/browsers.openDefaultBrowser` | cross-platform, no shell injection |
| Chunk/retry loops | per-platform ad hoc | one shared `withRetry(attempts, baseMs, isRetriable)` helper | uniform D-16 behavior; inject a `sleepFn` for tests |

**Key insight:** the risky parts are protocol quirks (308 handling, hex PKCE, rotating refresh tokens, 200-with-error bodies), not missing libraries.

## Runtime State Inventory
Not a rename/refactor phase. Omitted. (New persistent state introduced: `tokens.json`, `post-log.json`, `post-queue.json`; none pre-existing.)

## Common Pitfalls

### Pitfall 1: Build has no `-d:ssl`
**What goes wrong:** every https call raises "SSL support is not available. Cannot connect over SSL. Compile with -d:ssl to enable." [VERIFIED: compiled and ran a test program on this machine without and with `-d:ssl`; with it the call reaches oauth2.googleapis.com]. `honeyclip.nimble` build lines (106, 108) and test lines (58-66) have no `-d:ssl`, and `honeyclip.exe` contains no libssl strings. Phase 23 research claims the build "is already built with SSL for ElevenLabs"; that is not evidenced in the build files.
**How to avoid:** Wave 0: add `-d:ssl` to `make`, `windows`, `test` and coverage tasks; add a smoke check that `honeyclip --version` still runs. Runtime needs an OpenSSL DLL on PATH on Windows (stdlib dlopens `libssl-3-x64.dll`/`libssl-1_1-x64.dll`; present in System32 here). README must list the OpenSSL requirement. Unit tests against loopback http mocks do not need SSL, so the failure only shows on real uploads (UAT) — hence the explicit Wave 0 check.

### Pitfall 2: std/httpclient follows 308
**What goes wrong:** `httpclient.nim:1188` treats 301/302/303/307/308 as redirects. A `308 Resume Incomplete` from YouTube/TikTok resumable chunk PUTs (no `Location`) throws "location header expected" (line 534).
**How to avoid:** `RealHttpClient.request` uses `newHttpClient(maxRedirects = 0)`; also use it for OAuth endpoints. With `maxRedirects=0` the loop returns the 308 response unmodified [read of lines 1185-1215; confirm with a mock server test returning 308 + `Range`].

### Pitfall 3: Mock servers without `Connection: close` hang tests (Phase 23 lesson). All Python mock servers (OAuth token, YouTube session+chunks, TikTok, Meta, rupload) must send `Connection: close` and `Content-Length`.

### Pitfall 4: Rotating TikTok refresh token lost on crash. Persist new tokens atomically before any further use; keep the old file as `.bak` until the new write succeeds; take a lock for the refresh+save critical section.

### Pitfall 5: Hex vs base64url PKCE. TikTok docs require hex SHA-256 as the challenge (their own page flags it as differing from RFC 7636); Google requires base64url. Make the encoding a per-platform parameter and unit-test both against known vectors (RFC 7636 appendix B vector for base64url: verifier `dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk` -> challenge `E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM`).

### Pitfall 6: TikTok chunk math. `floor(size/chunk)` chunks means the last chunk is larger than `chunk_size`; sending `ceil` chunks yields `400`/`416`. Files < 5 MiB must be one chunk equal to file size. Unit-test boundaries (4.9 MiB, 5 MiB, 16 MiB, 16 MiB+1, 100 MiB).

### Pitfall 7: Google 256 KiB chunk alignment. Non-final chunks must be multiples of 256 KiB; a final chunk of any size. Test file sizes that are exact multiples and +1 byte.

### Pitfall 8: `publishAt` format/time zone. Send RFC 3339 UTC (`2026-12-25T18:30:00Z`), derived from local input; a past time publishes immediately (D-07 forbids anyway); DST-gap local times (e.g. 02:30 on spring-forward day) are normalized silently by Nim [ASSUMED] — re-render the resolved time in the confirmation prompt so the user sees what will happen.

### Pitfall 9: Queue overlap. Task Scheduler may start a second `queue run` while the first still uploads. Use an exclusive lock file (create with `fmWrite` exclusive via `createFile`/`open` + stale-lock timeout, e.g. 6 h) and per-entry state `queued -> uploading -> posted|failed`; on startup reset `uploading` entries older than the lock timeout to `queued` only after checking platform state is unknown (prefer `failed` + message to avoid duplicate posts).

### Pitfall 10: Duplicate posts after partial success. Write the log entry as soon as the platform returns an ID (YouTube 200/201 final response; TikTok `publish_id`; IG `media_publish` id) before polling or printing, so a crash does not cause a re-post.

### Pitfall 11: Windows Task Scheduler runs with a different profile/working dir. Resolve all paths absolute at queue time (store absolute clip path + file hash; on run, re-hash and fail clearly if the file changed/missing). `APPDATA` differs for SYSTEM; README: run the task as the same user.

### Pitfall 12: Caption/hashtag limits. IG: 30 hashtags max (error otherwise); TikTok 2200 UTF-16 code units (Nim strings are UTF-8 — count UTF-16 units when truncating); YouTube title forbids `<` `>` (strip) and tags >500 total are rejected wholesale (pre-trim). Truncate with a warning, never silently.

### Pitfall 13: Secret exposure. No debug logging of requests, no tokens in error messages (strip `Bearer ...`), `dry-run` must print metadata only, never tokens. Error messages from platforms may echo input; pass them through a `redact()` helper that removes known secret values before printing.

### Pitfall 14: Meta API version drift. Pin `apiVersion` in config; a retired version yields errors.

## Code Examples

### PKCE + state (std only)
```nim
import std/[base64, strutils, sysrand]
import checksums/sha2

proc b64url(s: openArray[byte]): string =
  base64.encode(s, safe = true).strip(chars = {'='})   # `encode` takes openArray[byte|char]

proc randomToken(nBytes = 32): string = b64url(urandom(nBytes))   # 43 chars

proc challengeS256(verifier: string, hex: bool): string =
  var st = initSha_256()
  st.update(verifier)
  let d = st.digest()                      # ShaDigest_256 (array[32, byte])
  if hex: ($d).toLowerAscii()              # TikTok: hex SHA-256 [CITED login-kit-desktop]
  else: b64url(d)                          # Google: base64url [CITED native-app]
```
(Verify `$digest` yields lowercase hex and `digest` indexable as bytes with a unit test against the RFC 7636 vector; checksums `sha_utils.$` is exported.)

### Loopback listener skeleton
```nim
import std/[net, nativesockets, strutils, uri, times]

proc waitForCode(port: Port, expectedState, path: string, timeoutSec = 300
                ): tuple[ok: bool, code, err: string] =
  let srv = newSocket()
  srv.setSockOpt(OptReuseAddr, true)
  srv.bindAddr(port, "127.0.0.1")         # loopback only: no firewall prompt, no LAN exposure
  srv.listen(1)
  let deadline = epochTime() + timeoutSec.float
  while epochTime() < deadline:
    var fds = @[srv.getFd]
    if selectRead(fds, 1000) <= 0: continue
    var client: Socket
    srv.accept(client)
    try:
      client.readLine(line, timeout = 5000)        # request line only; cap length
      # parse "GET /callback?code=..&state=.. HTTP/1.1"; compare state; reply 200/400 with
      # "Connection: close" and Content-Length; never print the query string
    finally: client.close()
  srv.close()
```
(Use the actual bound port from `srv.getLocalAddr()[1]` when `port = Port(0)`; build `redirect_uri` from it BEFORE opening the browser.)

### Local time to UTC for `--at`
```nim
import std/times
proc parseAt(s: string): Time =
  if s.endsWith("Z") or s.contains({'+'}) or (s.len > 19 and s[19..^1].contains('-')):
    # ISO with offset: normalize trailing Z -> +00:00, then parse "yyyy-MM-dd'T'HH:mm:sszzz"
    result = parse(s.replace("Z", "+00:00"), "yyyy-MM-dd'T'HH:mm:sszzz").toTime
  else:
    result = parse(s, "yyyy-MM-dd HH:mm", local()).toTime       # D-07 local zone
proc toRfc3339Utc(t: Time): string = t.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")
```
(Also accept `yyyy-MM-dd'T'HH:mm` local. Tests must inject "now" so past-time checks are deterministic.)

### Owner-only file
```nim
when defined(windows):
  # best effort; execProcess with args array, no shell
  discard execCmdEx("icacls", ...)  # or osproc.startProcess("icacls", args=[path, "/inheritance:r", "/grant:r", getEnv("USERNAME") & ":(R,W)"], options={poUsePath})
else:
  setFilePermissions(tmpPath, {fpUserRead, fpUserWrite})   # set on the .tmp BEFORE writing secrets, then moveFile
```
Warn (once, no secrets) if hardening fails. A unit test on Unix asserts mode `0600`; on Windows assert via `icacls` output contains only the current user (UAT-lite, skip when unavailable).

### Chunk planner (pure, unit-testable)
```nim
type Chunk = tuple[first, last: int64]          # inclusive
proc planTikTok(size, chunk: int64): seq[Chunk]    # floor(size/chunk) chunks, remainder in last; size<5MiB -> one
proc planGoogle(size, chunk: int64): seq[Chunk]    # chunk % 256KiB == 0, last any size
```

## Platform Limits Table (D-17 input)

| Check | YouTube | TikTok | Instagram Reels |
|-------|---------|--------|-----------------|
| Duration | none practical (<= 12 h default account); Shorts <= 3 min (warn only) | <= `max_video_post_duration_sec` from creator_info (API doc: up to 10 min); no lower bound documented | 3 s - 15 min |
| Aspect | any; Shorts needs square/vertical | 360-4096 px each side; any aspect | 0.01:1 - 10:1 (9:16 recommended); width <= 1920 |
| File size | <= 256 GiB | <= 4 GB | <= 300 MB |
| Container | `video/*` | MP4 (rec), WebM, MOV | MOV or MP4, moov at front, no edit lists |
| Video codec | any | H.264 (rec), H.265, VP8, VP9 | H.264 or HEVC, progressive, closed GOP, 4:2:0 |
| Audio | any | — | AAC <= 48 kHz, mono/stereo |
| FPS | any | 23-60 | 23-60 |
| Bitrate | — | — | video <= 25 Mbps |
| Caption/title | title 100, desc 5000, tags 500 total | caption 2200 UTF-16 | caption 2200, 30 hashtags, 20 mentions |
| Daily cap | 100 uploads/day/project (quota bucket) | ~15 API posts/creator/day; 5 users/day unaudited | 100 API posts/24 h (check endpoint); 400 containers/24 h |
Sources: see Sources. `MediaInfo` (`src/media.nim`) must expose duration, width, height, codec, fps, file size; add container/moov checks only if cheap (probe via ffmpeg bindings already present) — otherwise limit to duration/size/aspect/codec/fps and WARN on unverifiable items. TikTok `max_video_post_duration_sec` is only known after `creator_info` (network): dry-run uses 10 min default and notes it.

## State of the Art

| Old | Current | When | Impact |
|-----|---------|------|--------|
| Unverified YouTube projects locked private | Not restricted | Nov 2, 2026 (revision history) | D-12 messaging for YouTube becomes conditional |
| videos.insert ~1600 quota units of 10k/day | ~100 units, then dedicated bucket (100 uploads/day) | Dec 4, 2025 / Jun 1, 2026 (revision history; a search result gave Oct 15, 2026 for the first change — dates inconsistent, impact the same) | ~100 uploads/day per project |
| Google OOB copy/paste flow | Removed; loopback only | 2022-2023 | Paste fallback must paste the redirected URL (from the failed loopback page) or run on a machine with a browser; cannot use OOB |
| Instagram `business_*` scopes | `instagram_business_*` | Jan 27, 2025 | Use new names for Instagram-Login path |
| Shorts <= 60 s | <= 3 min, square or vertical | Oct 2024 / Dec 2025 classification | D-17 YouTube rule |

## Assumptions Log

| # | Claim | Section | Risk if Wrong |
|---|-------|---------|---------------|
| A1 | TikTok token endpoint is `https://open.tiktokapis.com/v2/oauth/token/` with form fields `client_key, client_secret, code, grant_type, redirect_uri, code_verifier`; refresh with `grant_type=refresh_token` | Pattern 2/4 | Login fails; fix is a one-line URL/field change, found in UAT |
| A2 | Facebook Login authorize URL, `fb_exchange_token` long-lived exchange (~60 d), `/me/accounts?fields=instagram_business_account` | Pattern 5 | IG login/account discovery needs rework |
| A3 | Facebook dev-mode apps accept `http://localhost` redirect | Pattern 2 | Instagram login must rely on paste fallback (already designed) |
| A4 | Google Desktop token endpoint may require `client_secret` in practice | Pattern 3 | Handled: send when configured |
| A5 | `prompt=consent` + `access_type=offline` needed to always get a refresh token | Pattern 2 | Missing refresh token on re-login |
| A6 | Default `categoryId=22`, `selfDeclaredMadeForKids=false` | Pattern 3 | API default behavior differs; user can override in template |
| A7 | Instagram-Login path (graph.instagram.com) does not support resumable upload | Pattern 5 | If it does, Page requirement could be dropped (simpler setup) |
| A8 | IG scope list for Facebook Login; Graph version default `v23.0` | Pattern 5 | Permission-denied at login; adjust in UAT |
| A9 | Nim `parse` normalizes DST-gap local times silently | Pitfall 8 | Wrong schedule instant by 1 h in rare case |
| A10 | IG private request policy (skip unless public explicitly requested) | Pattern 5 | Confirmed by user 2026-12-11 (CONTEXT D-18) |
| A11 | Windows `icacls /inheritance:r /grant:r USER:(R,W)` yields owner-only ACL | Code Examples | Token file readable by other users on shared machine |
| A12 | TikTok inbox/draft endpoint path | Pattern 4 | Optional stretch only |

## Open Questions (RESOLVED)

1. **Instagram login path and resumable upload** — RESOLVED: use Facebook Login path (documented resumable). UAT must confirm whether the Instagram-Login path with `rupload` works; if yes, switch default to drop the Page requirement. Carried as human-UAT.
2. **Instagram has no private posts; D-12 default-private conflict** — RESOLVED (user confirmed 2026-12-11, CONTEXT D-18): Instagram is skipped with a clear reason unless `--privacy public` or the template sets public for Instagram.
3. **TikTok token endpoint exact shape** — RESOLVED: pin the documented `/v2/oauth/token/` shape in mocks and mark it ASSUMED in code; real-endpoint confirmation is a human UAT item.
4. **YouTube Shorts handling** — RESOLVED: warn only; platform auto-classifies.
5. **Do queued posts for YouTube need the queue?** — RESOLVED: no; YouTube uses `publishAt`; only TikTok/Instagram queue. Edge: `--at` more than ~6 months out on YouTube [ASSUMED fine].
6. **Instagram rate-limit figure (100 vs 50)** — RESOLVED by calling `content_publishing_limit` at run time.
7. **Loopback port strategy** — RESOLVED: Google random port; TikTok and Meta use configurable fixed port (default e.g. 8976 [ASSUMED arbitrary], `redirectPort`/`redirectUri` config) since URIs must be pre-registered; allow `127.0.0.1:*` wildcard on TikTok if user registered it.
8. **-d:ssl in current builds** — RESOLVED for planning: Wave 0 adds `-d:ssl` to every compile task (Pitfall 1); OpenSSL runtime DLL note goes in README.

## Environment Availability

| Dependency | Required By | Available | Version | Fallback |
|------------|------------|-----------|---------|----------|
| Nim | build | yes | 2.2.2 | — |
| mingw gcc (choosenim) | Windows build | yes | `~/.choosenim/toolchains/mingw64` | — |
| OpenSSL runtime DLL | any https call | yes (System32 `libssl-1_1-x64.dll`, `libcrypto`) | 1.1 | document in README; stdlib also probes 3.x names |
| `checksums`, `toml_serialization` | PKCE, config | yes | 0.2.1 / 0.2.18 | — |
| Python 3 | e2e mock servers | yes (existing tests use it) | — | — |
| Real developer apps (Google, TikTok, Meta) | UAT only | no | — | human-UAT; never in automated tests |

**Missing with no fallback:** none for automated work.

## Validation Architecture

### Test Framework
| Property | Value |
|----------|-------|
| Framework | Nim stdlib `unittest` (unit suites, as `tests/unit_voice.nim`, `tests/voice/t_*.nim`) + Python `unittest` e2e (`tests/test_voice.py` pattern) |
| Config file | `honeyclip.nimble` `test` task; `tests/test.py` chains e2e suites |
| Quick run command | `nim c -d:ssl --path:src --gcc.exe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --gcc.linkerexe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" -r tests/unit_social.nim` (or per-file `tests/social/t_*.nim`) |
| Full suite command | `nimble test` then `python tests/test_social.py` and `python tests/test.py` |

### Phase Requirements -> Test Map
| Req ID | Behavior | Test Type | Automated Command | File Exists? |
|--------|----------|-----------|-------------------|-------------|
| SOCIAL-01 | YouTube initiate sends metadata+X-Upload headers; chunk plan multiples of 256 KiB; 308 continues; 200 yields id; 5xx retries; 404 session restarts; resume via `bytes */N` | unit (MockHttpClient + queued responses) | `...-r tests/social/t_youtube.nim` | Wave 0 |
| SOCIAL-01 | e2e upload to local mock YouTube server end-to-end incl. OAuth token endpoint | e2e python | `python tests/test_social.py -k youtube` | Wave 0 |
| SOCIAL-02 | creator_info -> init body (chunk math, privacy in options, SELF_ONLY mapping); 206/201 chunks; status poll; `error.code` non-ok in HTTP 200; unaudited error message | unit + e2e | `-r tests/social/t_tiktok.nim`, `-k tiktok` | Wave 0 |
| SOCIAL-03 | container create (REELS, resumable) -> rupload headers `offset`,`file_size`,`Authorization: OAuth` -> status poll FINISHED/ERROR -> media_publish; rate-limit pre-check | unit + e2e | `-r tests/social/t_instagram.nim`, `-k instagram` | Wave 0 |
| SOCIAL-04 | `--at` local/ISO parse, past-time error, UTC conversion; YouTube sets private+publishAt; TikTok/IG enqueue without network; `queue run` posts due entries, posts late (D-08), skips future, cancel removes, lock prevents concurrent run | unit + e2e | `-r tests/social/t_schedule.nim`, `-r tests/social/t_queue.nim` | Wave 0 |
| SOCIAL-05 | `[post]` TOML load, per-platform override merge, CLI flag precedence, placeholders incl. empty+warning, tag adaptation (YT tags vs `#hashtags`), caps/truncation | unit | `-r tests/social/t_metadata.nim` | Wave 0 |
| D-02/03/04 | PKCE vectors (base64url + hex), state check, loopback listener accepts valid callback, rejects wrong state/path, timeout; paste-URL parsing; token file 0600 (Unix), atomic save, env override, rotation persisted, accounts default/replace/logout | unit (listener driven by a client socket in-test) | `-r tests/social/t_oauth.nim`, `t_tokens.nim` | Wave 0 |
| D-14/15/16/17 | dedupe skip/`--force`; dry-run makes zero mock calls; non-TTY without `--yes` refuses; one platform failure doesn't stop others, exit 1; limits table pass/fail with hint | unit + e2e | `t_runner.nim`, `-k dryrun` | Wave 0 |
| Seam | `request` with headers/308 not followed; existing mocks still compile | unit | `-r tests/unit_broll`, `unit_voice` (regression) + `t_http_request.nim` against a tiny local Python 308 server | Wave 0 |

### Mock HTTP server strategy
- Python `http.server` threaded servers in `tests/test_social.py` (pattern of `tests/test_voice.py`), bound to `127.0.0.1:0`, base URLs injected through `HONEYCLIP_*_URL` env vars (`isAllowedBaseUrl` allows exact loopback http). Every response sets `Connection: close` and `Content-Length`.
- One mock per concern: OAuth token endpoint (issues rotating refresh tokens, can return `invalid_grant`), YouTube (initiate -> Location pointing to itself; chunk PUT validates `Content-Range` alignment, replies 308+`Range` then 201; can inject a 503 once), TikTok (creator_info, init, chunk PUT 206/201, status fetch sequence PROCESSING_UPLOAD -> PUBLISH_COMPLETE; can return unaudited error), Instagram/Graph (me/accounts, media, rupload, status_code sequence, media_publish, content_publishing_limit).
- Browser is never opened in tests: `HONEYCLIP_NO_BROWSER=1` (or `--no-browser`) prints the URL; the test client (Python) reads the printed URL, extracts `redirect_uri` and `state`, and GETs the callback itself. Set short retry sleeps via env (`HONEYCLIP_RETRY_SCALE=0`) so backoff tests run fast. A fake clock/`now` injection for scheduling tests.
- Test config via `HONEYCLIP_CONFIG`-style override? `loadConfig(pathOverride)` exists; e2e passes `APPDATA`/`XDG_CONFIG_HOME`/`LOCALAPPDATA`/`XDG_DATA_HOME` pointing at a temp dir so no real user files are touched.
- No real network, no real keys anywhere. A grep-based test fails if any test file contains an `https://` host other than documented constants or a token-looking string.

### Sampling Rate
- **Per task commit:** the relevant `tests/social/t_*.nim` file
- **Per wave merge:** `nimble test` (all unit suites incl. regression of voice/broll/audio) 
- **Phase gate:** full unit + `python tests/test_social.py` + `python tests/test.py` green

### Wave 0 Gaps
- [ ] `-d:ssl` added to all nimble compile lines; smoke check
- [ ] `tests/unit_social.nim` (or `tests/social/t_*.nim` set) + register in `nimble test` and `tests/test.py`
- [ ] `tests/test_social.py` with mock servers, fixtures (small mp4 from `resources/`, a >5 MiB generated file for chunk tests)
- [ ] `HttpClientLike.request` + `RealHttpClient`/`MockHttpClient` implementations; regression compile of QueueMock/PagedMock/LoopMock
- [ ] Env-overridable base URLs and `--no-browser` hook

### Human-UAT items (not automatable; need user-owned developer apps)
1. YouTube: real consent screen (check "In production" vs Testing), real upload private, scheduled upload (`publishAt`) flips public at time, Shorts classification of a vertical clip.
2. TikTok: real app with Content Posting API + `video.publish`, register redirect URI, real unaudited Direct Post lands SELF_ONLY on a private account; confirm token endpoint shape and hex PKCE acceptance; refresh rotation.
3. Instagram: real Business/Creator account + Page, dev-mode app, login redirect behavior (`localhost` vs paste), rupload resumable with FB Login, publish, container EXPIRED handling; test whether Instagram-Login path works with rupload.
4. Windows Task Scheduler running `honeyclip post queue run` for a due TikTok/IG entry; owner-only ACL on `tokens.json` verified with `icacls`.

## Security Domain

### Applicable ASVS Categories
| ASVS Category | Applies | Standard Control |
|---------------|---------|-----------------|
| V2 Authentication | yes | OAuth 2.0 code flow + PKCE (S256; hex for TikTok), `state` per attempt |
| V3 Session Management | yes | token lifetime handling, rotating refresh token persistence, logout deletes token (and best-effort revoke) |
| V4 Access Control | yes | token file owner-only; least-privilege scopes (`youtube.upload`, `video.publish`, IG publish scope only) |
| V5 Input Validation | yes | validate callback path/state/length, pasted URL parsing, base URL allow-list (`isAllowedBaseUrl`), template/metadata sanitization, clip path exists |
| V6 Cryptography | yes | CSPRNG (`sysrand`), SHA-256 from `checksums`; never hand-roll |
| V7 Error Handling & Logging | yes | no secrets in logs/errors; `redact()`; clean `Error!` line, no stack traces |
| V9 Communications | yes | https only for platform hosts (loopback http only for mocks/redirect); do not disable cert verification |

### Known Threat Patterns
| Pattern | STRIDE | Standard Mitigation |
|---------|--------|---------------------|
| OAuth CSRF / code injection into callback | Spoofing/Tampering | random `state` (32 bytes), exact compare, single-use listener, close after first valid callback |
| Authorization code interception by other local process | Info disclosure | PKCE S256; bind 127.0.0.1 only; random port for Google |
| Other local user reads tokens | Info disclosure | 0600 / owner-only ACL; atomic write with perms set before content; warn on failure |
| Token/secret in logs, argv, URLs | Info disclosure | never log; client secret and tokens only in POST bodies/Authorization header; never in query strings (Meta exchange via POST); don't accept secrets on the command line (env/config only); `post accounts` shows names only |
| Open redirect / SSRF via configurable base URLs | Tampering | `isAllowedBaseUrl` on all `HONEYCLIP_*_URL`; real hosts are constants; only follow `Location`/`upload_url`/`uri` returned by API after validating https + expected host suffix (`googleapis.com`, `tiktokapis.com`/`tiktokcdn*`, `rupload.facebook.com`) unless base override (tests) |
| Redirect following leaks `Authorization` | Info disclosure | `maxRedirects=0`; handle 308 manually |
| Malicious pasted URL/code | Tampering | parse with `std/uri`, require expected `state`, length caps, treat bare code as weaker (documented) |
| Local listener DoS/slowloris | DoS | 5 s read timeout, 8 KiB cap, one connection at a time, overall 5 min timeout |
| Posting content publicly by accident | Repudiation/Tampering (user harm) | private default, dry-run, confirmation, per-platform "will be public" notice, IG explicit-public rule |
| Queue file tampering / path traversal in queued clip path | Tampering | store absolute path + SHA-256; re-verify hash at run; refuse if mismatch; queue file same owner-only perms as it embeds metadata only (no tokens) |
| Duplicate/replayed posts | Repudiation | post-log dedupe keyed on hash+platform+account; log before polling |
| Refresh token race clobbering | Tampering/DoS | store lock + atomic save + `.bak` |
| Stale/revoked token silently failing | Spoofing | clear messages on 401/`invalid_grant`; instruct re-login |

## Project Constraints (from CLAUDE.md)
- Nim 2.2.2+; Windows native build uses choosenim mingw gcc: `nim c --gcc.exe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --gcc.linkerexe:"..." --path:src ...`; Windows builds disable LTO.
- Subcommands in `src/cmds/<name>.nim`, registered in `src/main.nim` and `src/cli.nim`.
- Unit tests via `nimble test` (`tests/unit*.nim`), E2E via `python3 tests/test.py` (needs `pip install av`); new suites registered like Phase 23.
- Secrets env-first then `config.toml`, never logged; errors are one `Error!` line exit 1, usage errors exit 2 (CONTEXT established patterns).
- Phase 23 review lessons: URL allow-listing, path safety, one request per connection, clean error messages; subclass signatures must match the seam.

## Sources

### Primary (HIGH confidence; fetched 2026-12-11)
- https://developers.google.com/youtube/v3/guides/using_resumable_upload_protocol - initiate/PUT/308/resume/chunk rules
- https://developers.google.com/youtube/v3/docs/videos/insert - endpoint, scopes, 256 GiB, 100 uploads/day bucket
- https://developers.google.com/youtube/v3/docs/videos - `publishAt`, `privacyStatus`, tags/title/description limits
- https://developers.google.com/youtube/v3/determine_quota_cost and https://developers.google.com/youtube/v3/revision_history - quota changes, Nov 2, 2026 private-lock reversal
- https://developers.google.com/identity/protocols/oauth2/native-app - loopback, PKCE, token endpoint, OOB removal
- https://support.google.com/youtube/answer/15424877 - Shorts <= 3 min, square/vertical
- https://developers.tiktok.com/doc/content-posting-api-reference-direct-post - init body, errors, 6/min
- https://developers.tiktok.com/doc/content-posting-api-media-transfer-guide - chunk rules, video limits
- https://developers.tiktok.com/doc/content-posting-api-reference-query-creator-info - creator_info
- https://developers.tiktok.com/doc/content-posting-api-reference-get-video-status - status values
- https://developers.tiktok.com/doc/content-sharing-guidelines - unaudited limits (5 users, SELF_ONLY, private account), 15 posts/day
- https://developers.tiktok.com/doc/login-kit-desktop - loopback allowed, hex PKCE, redirect URI rules
- https://developers.tiktok.com/doc/oauth-user-access-token-management - 2 h / 180 day, rotating refresh
- https://developers.facebook.com/docs/instagram-platform/content-publishing - flow, 100/24 h, no scheduling
- https://developers.facebook.com/documentation/instagram-platform/instagram-graph-api/reference/ig-user/media - Reels params and limits, Page requirement
- https://developers.facebook.com/documentation/instagram-platform/content-publishing/resumable-uploads - rupload headers, FB Login for Business only
- https://developers.facebook.com/docs/instagram-platform/instagram-api-with-instagram-login/business-login - IG Login tokens, scopes, redirect rules
- Local verification: Nim 2.2.2 `httpclient.nim` (308 redirect handling, lines 1185-1215), `-d:ssl` compile/run test, `checksums/sha2.nim` API

### Secondary (MEDIUM)
- Google OAuth testing-mode 7-day refresh token expiry: Google developer forum threads + production-readiness doc (https://developers.google.com/identity/protocols/oauth2/production-readiness/overview)
- Third-party Reels spec summaries (adaptlypost, ayrshare) only used to cross-check Meta limits

### Tertiary (LOW / ASSUMED)
- Facebook Login endpoint shapes, `fb_exchange_token`, TikTok token endpoint path, Graph API version: training knowledge (see Assumptions Log)

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH - all stdlib or existing dependency, APIs verified in source
- YouTube/TikTok protocols: HIGH - official docs fetched today
- Instagram: MEDIUM - docs inconsistent on resumable/login path and rate limit
- Architecture/seam changes: HIGH - based on reading `src/http_client.nim` and stdlib source
- Pitfalls: HIGH for 1-3, 5-7 (verified); MEDIUM for others

**Research date:** 2026-12-11
**Valid until:** 2026-12-25 for platform API details (fast-moving: YouTube/Meta policies changed within the last six weeks); stack findings 30 days
