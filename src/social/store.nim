## Post log (dedupe/history) and scheduled-post queue. Metadata only, never tokens.

import std/[json, os, strutils, times, sysrand]
import checksums/sha2
import types, schedule, filelock

type
  LogEntry* = object
    fileHash*, path*, account*, postId*, link*, state*, postedAt*, note*: string
    platform*: Platform

  QueueEntry* = object
    id*, path*, fileHash*, account*, dueAt*, createdAt*, state*, lastError*,
      postId*, link*, startedAt*: string
    platform*: Platform
    attempts*: int
    payload*: PostPayload
    force*: bool          ## --force: post even if the post log has this clip

const
  postLogName = "post-log.json"
  queueName = "post-queue.json"
  fileLockStaleSec* = 120
    ## Short "file" locks guard one load-modify-save of the queue or the post
    ## log; they are held for milliseconds, never across an upload.

var fileLockWaitMs* = 10_000
  ## How long enqueue/cancel/record wait for a busy queue or post log.

proc sha256File*(path: string): string =
  var ctx = initSha_256()
  let f = open(path, fmRead)
  defer: close(f)
  var buf = newString(1024 * 1024)
  while true:
    let n = f.readBuffer(addr buf[0], buf.len)
    if n <= 0: break
    ctx.update(buf.toOpenArray(0, n - 1))
  result = toLowerAscii($ctx.digest())

proc atomicWrite(path, content: string) =
  createDir(parentDir(path))
  # Unique temp name, so two writers never collide on the same .tmp file.
  var tag = ""
  for c in urandom(6): tag.add toHex(int(c), 2).toLowerAscii()
  let tmp = path & "." & tag & ".tmp"
  writeFile(tmp, content)
  when not defined(windows):
    setFilePermissions(tmp, {fpUserRead, fpUserWrite})
  moveFile(tmp, path)

proc parsePlatform(s: string): Platform =
  for p in Platform:
    if $p == s: return p
  raise newException(ValueError, "unknown platform")

proc parsePrivacy(s: string): Privacy =
  for p in Privacy:
    if $p == s: return p
  prPrivate

proc str(n: JsonNode, k: string): string =
  if n.kind == JObject and n.hasKey(k) and n[k].kind == JString: n[k].getStr() else: ""

proc strSeq(n: JsonNode, k: string): seq[string] =
  if n.kind == JObject and n.hasKey(k) and n[k].kind == JArray:
    for x in n[k]: result.add x.getStr()

proc toJson(e: LogEntry): JsonNode =
  %*{"fileHash": e.fileHash, "path": e.path, "account": e.account,
     "postId": e.postId, "link": e.link, "state": e.state,
     "postedAt": e.postedAt, "note": e.note, "platform": $e.platform}

proc logFromJson(n: JsonNode): LogEntry =
  result = LogEntry(fileHash: n.str("fileHash"), path: n.str("path"),
    account: n.str("account"), postId: n.str("postId"), link: n.str("link"),
    state: n.str("state"), postedAt: n.str("postedAt"), note: n.str("note"),
    platform: parsePlatform(n.str("platform")))

proc loadPostLog*(dir: string): seq[LogEntry] =
  let p = dir / postLogName
  if not fileExists(p): return @[]
  try:
    let j = parseJson(readFile(p))
    if j.kind != JArray: raise newException(ValueError, "not an array")
    for n in j: result.add logFromJson(n)
  except CatchableError:
    raise newException(ValueError, "cannot read " & postLogName & " (corrupt)")

proc findPosted*(log: seq[LogEntry], hash: string, p: Platform,
                 account: string): tuple[found: bool, entry: LogEntry] =
  ## Any log entry (posted or pending) counts; a "posted" entry is preferred
  ## over a "pending" one, so an old pending entry never hides a later post.
  result = (false, LogEntry())
  for e in log:
    if e.fileHash == hash and e.platform == p and e.account == account:
      if e.state == "posted": return (true, e)
      if not result.found: result = (true, e)

proc withFileLock(lock, what: string, body: proc() {.closure.}) =
  createDir(parentDir(lock))
  if not acquireLock(lock, fileLockStaleSec, fileLockWaitMs):
    raise newException(IOError, what & " is busy (another honeyclip process " &
      "is updating it); try again")
  try:
    body()
  finally:
    releaseLock(lock)

proc postLogLockPath*(dir: string): string = dir / "post-log.lock.d"

proc recordPosted*(dir: string, e: LogEntry) =
  withFileLock(postLogLockPath(dir), postLogName, proc() =
    var log = loadPostLog(dir)
    var done = false
    for x in log.mitems:
      if x.fileHash == e.fileHash and x.platform == e.platform and
         x.account == e.account and x.postId == e.postId:
        x = e
        done = true
        break
    if not done: log.add e
    var arr = newJArray()
    for x in log: arr.add toJson(x)
    atomicWrite(dir / postLogName, pretty(arr)))

# ---- queue ----

proc newQueueId*(): string =
  let b = urandom(4)
  for c in b: result.add toHex(int(c), 2).toLowerAscii()

proc queueLockPath*(dir: string): string = dir / "queue-run.lock.d"
  ## Long lock: one `queue run` at a time.

proc queueFileLockPath*(dir: string): string = dir / "queue.lock.d"
  ## Short lock: every load-modify-save of the queue file (enqueue, cancel,
  ## and each state change made by a queue run).

proc toJson(e: QueueEntry): JsonNode =
  let p = e.payload
  %*{"id": e.id, "path": e.path, "fileHash": e.fileHash, "account": e.account,
     "dueAt": e.dueAt, "createdAt": e.createdAt, "state": e.state,
     "lastError": e.lastError, "postId": e.postId, "link": e.link,
     "startedAt": e.startedAt, "platform": $e.platform, "attempts": e.attempts,
     "force": e.force,
     "payload": {"platform": $p.platform, "title": p.title,
       "description": p.description, "caption": p.caption, "tags": p.tags,
       "privacy": $p.privacy, "publishAt": p.publishAt, "notes": p.notes,
       "skipReason": p.skipReason}}

proc queueFromJson(n: JsonNode): QueueEntry =
  result = QueueEntry(id: n.str("id"), path: n.str("path"),
    fileHash: n.str("fileHash"), account: n.str("account"),
    dueAt: n.str("dueAt"), createdAt: n.str("createdAt"), state: n.str("state"),
    lastError: n.str("lastError"), postId: n.str("postId"), link: n.str("link"),
    startedAt: n.str("startedAt"), platform: parsePlatform(n.str("platform")))
  if n.hasKey("attempts") and n["attempts"].kind == JInt:
    result.attempts = n["attempts"].getInt()
  if n.hasKey("force") and n["force"].kind == JBool:
    result.force = n["force"].getBool()
  if n.hasKey("payload") and n["payload"].kind == JObject:
    let p = n["payload"]
    result.payload = PostPayload(platform: parsePlatform(p.str("platform")),
      title: p.str("title"), description: p.str("description"),
      caption: p.str("caption"), tags: p.strSeq("tags"),
      privacy: parsePrivacy(p.str("privacy")), publishAt: p.str("publishAt"),
      notes: p.strSeq("notes"), skipReason: p.str("skipReason"))

proc loadQueue*(dir: string): seq[QueueEntry] =
  let p = dir / queueName
  if not fileExists(p): return @[]
  try:
    let j = parseJson(readFile(p))
    if j.kind != JArray: raise newException(ValueError, "not an array")
    for n in j: result.add queueFromJson(n)
  except CatchableError:
    raise newException(ValueError, "cannot read " & queueName & " (corrupt)")

proc saveQueue*(dir: string, q: seq[QueueEntry]) =
  var arr = newJArray()
  for x in q: arr.add toJson(x)
  atomicWrite(dir / queueName, pretty(arr))

proc updateQueue*(dir: string,
                  f: proc(q: var seq[QueueEntry]): bool {.closure.}) =
  ## Load, modify and save the queue under the queue file lock. `f` returns
  ## true when it changed something. Raises IOError when the queue stays busy.
  withFileLock(queueFileLockPath(dir), queueName, proc() =
    var q = loadQueue(dir)
    if f(q): saveQueue(dir, q))

proc findQueued*(q: seq[QueueEntry], hash: string, p: Platform,
                 account: string): tuple[found: bool, entry: QueueEntry] =
  ## A queued or uploading entry for the same clip, platform and account.
  for x in q:
    if x.state in ["queued", "uploading"] and x.fileHash == hash and
       x.platform == p and x.account == account:
      return (true, x)

proc enqueuePost*(dir: string, e: QueueEntry): string =
  if not isAbsolute(e.path):
    raise newException(ValueError, "queued clip path must be absolute")
  var x = e
  if x.id == "": x.id = newQueueId()
  if x.state == "": x.state = "queued"
  if x.createdAt == "": x.createdAt = toRfc3339Utc(getTime())
  updateQueue(dir, proc(q: var seq[QueueEntry]): bool =
    if not x.force and x.state == "queued":
      let dup = findQueued(q, x.fileHash, x.platform, x.account)
      if dup.found:
        raise newException(ValueError, "this clip is already queued for " &
          platformLabel(x.platform) & " (id " & dup.entry.id &
          "); use --force to queue it again")
    q.add x
    true)
  x.id

proc cancelQueued*(dir, id: string): tuple[ok: bool, msg: string] =
  var res: tuple[ok: bool, msg: string]
  updateQueue(dir, proc(q: var seq[QueueEntry]): bool =
    var hits: seq[int]
    for i, x in q:
      if x.id == id or (id.len >= 4 and x.id.startsWith(id)):
        hits.add i
    if hits.len == 0:
      res = (false, "no queued post with id " & id)
      return false
    if hits.len > 1:
      res = (false, "id " & id & " is ambiguous")
      return false
    if q[hits[0]].state != "queued":
      res = (false, "post " & q[hits[0]].id & " is " & q[hits[0]].state &
             ", only queued posts can be cancelled")
      return false
    q[hits[0]].state = "cancelled"
    res = (true, "cancelled " & q[hits[0]].id)
    true)
  res

proc dueEntries*(q: seq[QueueEntry], now: Time): seq[int] =
  for i, x in q:
    if x.state == "queued":
      try:
        if parseRfc3339(x.dueAt) <= now: result.add i
      except CatchableError: discard

proc resetStaleUploading*(q: var seq[QueueEntry], now: Time,
                          staleSec: int = 21600): int =
  for x in q.mitems:
    if x.state != "uploading": continue
    var stale = true
    try:
      stale = (now - parseRfc3339(x.startedAt)).inSeconds >= staleSec
    except CatchableError: discard
    if stale:
      x.state = "failed"
      x.lastError = "upload interrupted; check the platform before posting again"
      inc result
