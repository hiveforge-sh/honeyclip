## Shared vocabulary for Phase 24 social posting. Imports std only.

import std/strutils

type
  Platform* = enum
    pYoutube = "youtube"
    pTiktok = "tiktok"
    pInstagram = "instagram"

  Privacy* = enum
    prPrivate = "private"
    prUnlisted = "unlisted"
    prPublic = "public"

  PostPayload* = object
    platform*: Platform
    title*, description*, caption*: string
    tags*: seq[string]
    privacy*: Privacy
    publishAt*: string      ## RFC 3339 UTC, YouTube native schedule only
    notes*: seq[string]     ## user-facing notices
    skipReason*: string     ## non-empty = do not post here

  UploadOutcome* = object
    ok*: bool
    postId*, link*, err*: string
    forcedPrivate*, pendingLink*: bool
    notes*: seq[string]

  ResultStatus* = enum
    rsPosted = "posted"
    rsQueued = "queued"
    rsSkipped = "skipped"
    rsFailed = "failed"
    rsDryRun = "dry-run"

  PostResult* = object
    platform*: Platform
    account*: string
    status*: ResultStatus
    postId*, link*, message*: string

  TokenRecord* = object
    accessToken*, refreshToken*: string
    expiresAt*, refreshExpiresAt*, obtainedAt*: int64  ## unix seconds, 0 = unknown
    scope*, openId*, igUserId*: string

  TokenResult* = tuple[ok: bool, token: string, account: string,
                       rec: TokenRecord, err: string]

  ClipFacts* = object
    path*: string
    sizeBytes*: int64
    durationSec*, fps*: float
    width*, height*: int
    videoCodec*, audioCodec*, container*: string
    audioSampleRate*: int
    bitrate*: int64

  OnPostId* = proc(postId: string) {.closure.}

  SocialError* = object of CatchableError

proc platformLabel*(p: Platform): string =
  case p
  of pYoutube: "YouTube"
  of pTiktok: "TikTok"
  of pInstagram: "Instagram"

proc parsePlatform*(s: string): Platform =
  case s.strip().toLowerAscii()
  of "youtube": pYoutube
  of "tiktok": pTiktok
  of "instagram": pInstagram
  else:
    raise newException(ValueError,
      "unknown platform '" & s.strip() & "' (expected: youtube, tiktok, instagram)")

proc parsePlatformList*(s: string): seq[Platform] =
  for part in s.split(','):
    if part.strip() == "": continue
    let p = parsePlatform(part)
    if p notin result: result.add p
  if result.len == 0:
    raise newException(ValueError,
      "no platforms given (expected: youtube, tiktok, instagram)")

proc parsePrivacy*(s: string): Privacy =
  case s.strip().toLowerAscii()
  of "private": prPrivate
  of "unlisted": prUnlisted
  of "public": prPublic
  else:
    raise newException(ValueError,
      "unknown privacy '" & s.strip() & "' (expected: private, unlisted, public)")
