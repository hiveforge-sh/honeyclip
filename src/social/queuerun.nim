## Unattended queue runner (SOCIAL-04): posts due TikTok/Instagram entries,
## lists history and queue, cancels queued posts. Approval was given when the
## post was scheduled (D-06, D-15), so no prompt is ever shown here.

import std/[os, strutils, times]
import ./[types, schedule, store, filelock, runner]

const
  lockStaleSec = 21600
  lateNoticeSec = 60

proc say(d: RunnerDeps, s: string) =
  if d.echoFn != nil: d.echoFn(s) else: echo s

proc short(s: string): string =
  if s.len > 8: s[0 ..< 8] else: s

proc runQueueLocked(d: RunnerDeps): int =
  var q = loadQueue(d.dataDir)
  let reset = resetStaleUploading(q, d.now(), lockStaleSec)
  if reset > 0: saveQueue(d.dataDir, q)
  let due = dueEntries(q, d.now())
  if due.len == 0:
    say d, "no posts are due"
    return 0
  var failed = 0
  var posted = 0
  for i in due:
    var e = q[i]
    let label = platformLabel(e.platform) & " " & e.id
    # Late notice (D-08): post anyway, but say so.
    try:
      let due = parseRfc3339(e.dueAt)
      if (d.now() - due).inSeconds > lateNoticeSec:
        say d, label & ": posting late, it was due " & formatLocal(due) &
          " (late by " & lateBy(due, d.now()) & ")"
    except CatchableError:
      discard
    # Re-verify the clip (T-24-10).
    var bad = ""
    if not fileExists(e.path):
      bad = "clip is missing: " & e.path
    else:
      try:
        if sha256File(e.path) != e.fileHash:
          bad = "clip changed since it was queued (SHA-256 mismatch)"
      except CatchableError as ex:
        bad = "cannot read clip: " & ex.msg
    if bad != "":
      q[i].state = "failed"
      q[i].lastError = bad
      saveQueue(d.dataDir, q)
      say d, label & ": failed - " & bad
      inc failed
      continue
    # Dedupe against the post log (T-24-11).
    let dup = findPosted(loadPostLog(d.dataDir), e.fileHash, e.platform, e.account)
    if dup.found and dup.entry.state == "posted":
      q[i].state = "posted"
      q[i].postId = dup.entry.postId
      q[i].link = dup.entry.link
      saveQueue(d.dataDir, q)
      say d, label & ": already posted " & dup.entry.link & ", not uploading again"
      inc posted
      continue
    # Mark uploading before publishing so a crash is detectable.
    q[i].state = "uploading"
    q[i].startedAt = toRfc3339Utc(d.now())
    q[i].attempts = e.attempts + 1
    saveQueue(d.dataDir, q)
    var r: PostResult
    try:
      r = publishOne(d, e.platform, e.account, e.path, e.fileHash, e.payload,
                     d.facts(e.path))
    except CatchableError as ex:
      r = PostResult(platform: e.platform, account: e.account,
                     status: rsFailed, message: ex.msg)
    if r.status == rsPosted:
      q[i].state = "posted"
      q[i].postId = r.postId
      q[i].link = r.link
      q[i].lastError = ""
      inc posted
      say d, label & ": posted " & r.link
    else:
      q[i].state = "failed"
      q[i].lastError = r.message
      if r.postId != "": q[i].postId = r.postId
      inc failed
      say d, label & ": failed - " & r.message
    saveQueue(d.dataDir, q)
  say d, "queue run done: " & $posted & " posted, " & $failed & " failed"
  if failed > 0: 1 else: 0

proc runQueue*(d: RunnerDeps): int =
  let lock = queueLockPath(d.dataDir)
  createDir(d.dataDir)
  if not acquireLock(lock, lockStaleSec, 0):
    say d, "another queue run is in progress"
    return 0
  try:
    result = runQueueLocked(d)
  except CatchableError as ex:
    say d, "Error! " & ex.msg
    result = 1
  finally:
    releaseLock(lock)

proc listPosts*(d: RunnerDeps): int =
  say d, "Posted"
  var log: seq[LogEntry]
  var q: seq[QueueEntry]
  try:
    log = loadPostLog(d.dataDir)
    q = loadQueue(d.dataDir)
  except ValueError as ex:
    say d, "Error! " & ex.msg
    return 1
  if log.len == 0: say d, "  (none)"
  for e in log:
    let what = if e.link != "": e.link else: e.postId
    say d, "  " & e.postedAt & "  " & platformLabel(e.platform) & "  " &
      e.account & "  " & what & "  " & extractFilename(e.path) &
      "  [" & e.state & ", " & short(e.fileHash) & "]"
  say d, "Queue"
  if q.len == 0: say d, "  (none)"
  for e in q:
    var due = e.dueAt
    try: due = formatLocal(parseRfc3339(e.dueAt))
    except CatchableError: discard
    var line = "  " & e.id & "  " & due & "  " & platformLabel(e.platform) &
      "  " & e.account & "  " & e.state & "  " & extractFilename(e.path)
    if e.state == "failed" and e.lastError != "": line.add "  - " & e.lastError
    say d, line
  0

proc cancelQueue*(d: RunnerDeps, id: string): int =
  try:
    let r = cancelQueued(d.dataDir, id)
    if r.ok:
      say d, "Cancelled " & r.msg.replace("cancelled ", "")
      return 0
    say d, "Error! " & r.msg
  except CatchableError as ex:
    say d, "Error! " & ex.msg
  1
