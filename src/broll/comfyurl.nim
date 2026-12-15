## ComfyUI URL policy for honeyclip
##
## Strict by default: the URL must pass the shared `isAllowedBaseUrl` helper
## (https, or plain http only to an exact loopback host). A ComfyUI-only
## opt-in additionally allows plain-http hosts (LAN, WSL, Docker).
##
## `isAllowedBaseUrl` is intentionally NOT widened (FIX-04): social posting
## and OAuth rely on it, so the escape hatch lives here and nowhere else.
## These procs are pure: no network, no logging, so callers can run them
## before any reachability probe.

import std/[os, strutils, uri]
import ../http_client

const
  AllowInsecureComfyFlag* = "--allow-insecure-comfy"
  AllowInsecureComfyEnv* = "HONEYCLIP_ALLOW_INSECURE_COMFY"

proc comfyInsecureOptIn*(flag: bool): bool =
  ## True when the CLI flag is set or the env var is exactly "1".
  flag or getEnv(AllowInsecureComfyEnv) == "1"

proc hasQueryOrFragment(url: string): bool =
  ## Endpoints are built as `base & "/path"`, so a query or fragment in the
  ## base would swallow the path (WR-02): `http://h#x/system_stats` probes `/`.
  try:
    let u = parseUri(url)
    result = u.query != "" or u.anchor != "" or '?' in url or '#' in url
  except CatchableError:
    result = false

proc checkComfyUrl*(url: string, allowInsecure: bool): string =
  ## Returns "" when the URL is allowed, else a one-line rejection message.
  ## Messages never include the URL (it may carry credentials or tokens).
  if hasQueryOrFragment(url):
    return "ComfyUI URL rejected: it must not contain a ?query or #fragment; " &
      "give only the server address, e.g. https://comfy.example.com or http://127.0.0.1:8188"
  if isAllowedBaseUrl(url):
    return ""
  if allowInsecure:
    try:
      let u = parseUri(url)
      if u.scheme.toLowerAscii == "http" and u.hostname != "" and
         u.username == "" and u.password == "":
        return ""
    except CatchableError:
      discard
    return "ComfyUI URL rejected: even with " & AllowInsecureComfyFlag &
      ", the URL must be http or https with a host and no user:password@ credentials"
  "ComfyUI URL rejected: it must use https, or plain http only to localhost, " &
    "127.0.0.1 or [::1]. For a ComfyUI on your LAN, WSL or Docker over plain http, pass " &
    AllowInsecureComfyFlag & " or set " & AllowInsecureComfyEnv & "=1."

proc normalizeComfyUrl*(url: string): string =
  ## Drop trailing slashes so `base & "/system_stats"` never yields `//system_stats`
  ## (a 404 that would make `--backend auto` silently fall back to paid Veo).
  result = url
  while result.len > 0 and result[^1] == '/' and not result.endsWith("://"):
    result.setLen(result.len - 1)
