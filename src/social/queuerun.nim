## Unattended queue runner (SOCIAL-04): posts due TikTok/Instagram entries,
## lists history and queue, cancels queued posts. Approval was given when the
## post was scheduled (D-06, D-15), so no prompt is ever shown here.

import std/[os, strutils, times]
import ./[types, schedule, store, filelock, runner]

const
  lockStaleSec = 21600
    ## Backstop only: a lock whose process has exited is broken at once
    ## (filelock checks the recorded pid), whatever its age.
  lateNoticeSec = 60
  busyErrorSec* = 3600
    ## A queue run still holding the lock after this long is reported as an
    ## error (exit 1), so Task Scheduler / cron show the queue is stuck.

proc say(d: RunnerDeps, s: string) =
  if d.echoFn != nil: d.echoFn(s) else: echo s

proc short(s: string): string =
  if s.len > 8: s[0 ..< 8] else: s

proc claimQueued(d: RunnerDeps, id: string,
                 f: proc(x: var QueueEntry) {.closure.}): bool =
  ## Apply `f` to entry `id` under the queue file lock, but only while it is
  ## still queued (a concurrent `queue cancel` wins). False when it is not.
  var ok = false
  updateQueue(d.dataDir, proc(q: var seq[QueueEntry]): bool =
    for x in q.mitems:
      if x.id == id and x.state == "queued":
        f(x)
        ok = true
        return true
    false)
  ok

proc updateEntry(d: RunnerDeps, id: string, f: proc(x: var QueueEntry) {.closure.}) =
  ## Apply `f` to entry `id` under the queue file lock (re-read first).
  updateQueue(d.dataDir, proc(q: var seq[QueueEntry]): bool =
    for x in q.mitems:
      if x.id == id:
        f(x)
        return true
    false)

proc currentEntry(d: RunnerDeps, id: string): tuple[found: bool, e: QueueEntry] =
  for x in loadQueue(d.dataDir):
    if x.id == id: return (true, x)

proc runQueueLocked(d: RunnerDeps): int =
  # The queue file is never held in memory across an upload: every change is
  # a short locked re-read + update of one entry, so a concurrent
  # `queue cancel` or `post --at` is never overwritten (CR-02).
  var dueIds: seq[string]
  updateQueue(d.dataDir, proc(q: var seq[QueueEntry]): bool =
    result = resetStaleUploading(q, d.now(), lockStaleSec) > 0
    for i in dueEntries(q, d.now()): dueIds.add q[i].id)
  if dueIds.len == 0:
    say d, "no posts are due"
    return 0
  var failed = 0
  var posted = 0
  var skipped = 0
  for id in dueIds:
    let cur = currentEntry(d, id)
    if not cur.found or cur.e.state != "queued":
      say d, id & ": " & (if cur.found: "now " & cur.e.state else: "removed") &
        ", skipping"
      inc skipped
      continue
    let e = cur.e
    let label = platformLabel(e.platform) & " " & e.id
    # Late notice (D-08): post anyway, but say so.
    try:
      let dueAt = parseRfc3339(e.dueAt)
      if (d.now() - dueAt).inSeconds > lateNoticeSec:
        say d, label & ": posting late, it was due " & formatLocal(dueAt) &
          " (late by " & lateBy(dueAt, d.now()) & ")"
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
      if claimQueued(d, id, proc(x: var QueueEntry) =
          x.state = "failed"
          x.lastError = bad):
        say d, label & ": failed - " & bad
        inc failed
      else:
        say d, label & ": cancelled meanwhile, skipping"
        inc skipped
      continue
    # Dedupe against the post log (T-24-11), skipped for --force posts (WR-02).
    let dup = if e.force: (found: false, entry: LogEntry())
              else: findPosted(loadPostLog(d.dataDir), e.fileHash, e.platform, e.account)
    if dup.found and dup.entry.state != "posted":
      # A pending entry means an earlier upload reached the platform (the
      # post id was issued) but was never confirmed: treat it as in flight
      # and never upload again on our own (WR-01).
      let note = "an earlier upload of this clip is unconfirmed (post id " &
        dup.entry.postId & "); check " & platformLabel(e.platform) &
        ", then queue it again with --force if it did not post"
      if claimQueued(d, id, proc(x: var QueueEntry) =
          x.state = "skipped"
          x.postId = dup.entry.postId
          x.lastError = note):
        say d, label & ": not uploading - " & note
      else:
        say d, label & ": cancelled meanwhile, skipping"
      inc skipped
      continue
    if dup.found:
      if claimQueued(d, id, proc(x: var QueueEntry) =
          x.state = "posted"
          x.postId = dup.entry.postId
          x.link = dup.entry.link):
        say d, label & ": already posted " & dup.entry.link & ", not uploading again"
        inc posted
      else:
        say d, label & ": cancelled meanwhile, skipping"
        inc skipped
      continue
    # Claim it (queued -> uploading) before publishing, so a crash is
    # detectable and a cancel that arrives first prevents the upload.
    let startedAt = toRfc3339Utc(d.now())
    if not claimQueued(d, id, proc(x: var QueueEntry) =
        x.state = "uploading"
        x.startedAt = startedAt
        x.attempts = x.attempts + 1):
      say d, label & ": cancelled meanwhile, skipping"
      inc skipped
      continue
    var r: PostResult
    try:
      r = publishOne(d, e.platform, e.account, e.path, e.fileHash, e.payload,
                     d.facts(e.path))
    except CatchableError as ex:
      r = PostResult(platform: e.platform, account: e.account,
                     status: rsFailed, message: ex.msg)
    if r.status == rsPosted:
      updateEntry(d, id, proc(x: var QueueEntry) =
        x.state = "posted"
        x.postId = r.postId
        x.link = r.link
        x.lastError = "")
      inc posted
      say d, label & ": posted " & r.link
    else:
      updateEntry(d, id, proc(x: var QueueEntry) =
        x.state = "failed"
        x.lastError = r.message
        if r.postId != "": x.postId = r.postId)
      inc failed
      say d, label & ": failed - " & r.message
  say d, "queue run done: " & $posted & " posted, " & $failed & " failed" &
    (if skipped > 0: ", " & $skipped & " skipped" else: "")
  if failed > 0: 1 else: 0

proc runQueue*(d: RunnerDeps): int =
  let lock = queueLockPath(d.dataDir)
  createDir(d.dataDir)
  if not acquireLock(lock, lockStaleSec, 0):
    let o = readOwner(lock)
    let age = getTime().toUnix - o.time
    let mins = max(age, 0) div 60
    let who = (if o.pid > 0: "pid " & $o.pid & ", " else: "") &
      "started " & $mins & "m ago"
    if age > busyErrorSec:
      say d, "Error! another queue run has held the queue for over " &
        $(busyErrorSec div 60) & " minutes (" & who & "); if no honeyclip " &
        "process is running, delete " & lock
      return 1
    say d, "another queue run is in progress (" & who & ")"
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
    if e.state in ["failed", "skipped"] and e.lastError != "":
      line.add "  - " & e.lastError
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
