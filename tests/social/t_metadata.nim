import std/[unittest, strutils, os, times, sequtils]
import batch/templates
import social/[types, metadata]

proc pd(): PlaceholderData =
  PlaceholderData(videoTitle: "Talk", filename: "Talk.mp4", clipIndex: "3",
                  date: "2026-12-11")

proc tmpDir(name: string): string =
  result = getTempDir() / name
  removeDir(result)
  createDir(result)

suite "renderText":
  test "fills known placeholders":
    var w: seq[string]
    check renderText("${VIDEO_TITLE} #${CLIP_INDEX}", pd(), w) == "Talk #3"
    check w.len == 0
  test "empty and unknown placeholders warn and never ship":
    var w: seq[string]
    check renderText("Chapter: ${CHAPTER}", pd(), w) == "Chapter:"
    check w.len == 1 and "${CHAPTER}" in w[0]
    w = @[]
    check renderText("x ${NOPE} y", pd(), w) == "x y"
    check "unknown placeholder ${NOPE}" in w[0]
    w = @[]
    check "${" notin renderText("a ${BROKEN", pd(), w)
  test "bare {hook}-style tokens warn with the right spelling (WR-08)":
    var w: seq[string]
    check renderText("{hook} and {Video_Title}", pd(), w) == "{hook} and {Video_Title}"
    check w.len == 2
    check "use ${HOOK}" in w[0] and "'{hook}'" in w[0]
    check "use ${VIDEO_TITLE}" in w[1]
    w = @[]
    discard renderText("json {a: 1} and {} and {NOTAPLACEHOLDER}", pd(), w)
    check w.len == 0

suite "resolveFields":
  test "precedence CLI > platform > shared, default private":
    var sec = PostSection(title: "shared", tags: @["s"])
    sec.youtube.title = "yt"
    var cli: CliMeta
    check resolveFields(sec, pYoutube, cli).title == "yt"
    check resolveFields(sec, pTiktok, cli).title == "shared"
    cli.title = "cli"; cli.titleSet = true
    check resolveFields(sec, pYoutube, cli).title == "cli"
    check resolveFields(sec, pYoutube, cli).privacy == "private"
    check resolveFields(sec, pYoutube, cli).tags == @["s"]
    cli.tagsSet = true
    check resolveFields(sec, pYoutube, cli).tags.len == 0

suite "buildPayload youtube":
  test "title, description, tags caps":
    var sec = PostSection(title: "<b>Hi</b>")
    var (pl, w) = buildPayload(sec, pYoutube, CliMeta(), pd(), "")
    check pl.title == "bHi/b"
    sec.title = repeat("x", 150)
    sec.description = repeat("d", 6000)
    (pl, w) = buildPayload(sec, pYoutube, CliMeta(), pd(), "")
    check pl.title.len == 100
    check pl.description.len == 5000
    check w.len >= 2
    sec.title = "t"
    sec.tags = @[repeat("a", 300), "b c", repeat("z", 250), "late"]
    (pl, w) = buildPayload(sec, pYoutube, CliMeta(), pd(), "")
    check pl.tags == @[repeat("a", 300), "b c"]
    check w.anyIt("tags" in it)
  test "empty title falls back":
    var (pl, w) = buildPayload(PostSection(), pYoutube, CliMeta(), pd(), "")
    check pl.title == "Talk"
    check w.len == 1
  test "hashtags mode":
    let sec = PostSection(title: "t", description: "d", tags: @["a", "b"], tagsMode: "hashtags")
    let (pl, _) = buildPayload(sec, pYoutube, CliMeta(), pd(), "")
    check pl.tags.len == 0
    check pl.description == "d\n\n#a #b"
  test "scheduled with explicit public (cli, platform, shared) -> private + publishAt":
    let at = "2026-12-25T16:30:00Z"
    var cli = CliMeta(privacy: "public")
    var (pl, _) = buildPayload(PostSection(title: "t"), pYoutube, cli, pd(), at)
    check pl.privacy == prPrivate and pl.publishAt == at and pl.skipReason == ""
    check pl.notes.anyIt("becomes public" in it)
    var sec = PostSection(title: "t"); sec.youtube.privacy = "public"
    (pl, _) = buildPayload(sec, pYoutube, CliMeta(), pd(), at)
    check pl.publishAt == at and pl.privacy == prPrivate
    sec = PostSection(title: "t", privacy: "public")
    (pl, _) = buildPayload(sec, pYoutube, CliMeta(), pd(), at)
    check pl.publishAt == at and pl.skipReason == ""
  test "scheduled with default private is skipped (D-19)":
    let (pl, _) = buildPayload(PostSection(title: "t"), pYoutube, CliMeta(), pd(), "2026-12-25T16:30:00Z")
    check "--at" in pl.skipReason
    check "--privacy public" in pl.skipReason
    check "[post.youtube] privacy = \"public\"" in pl.skipReason
    check pl.publishAt == ""
  test "scheduled unlisted is skipped":
    let (pl, _) = buildPayload(PostSection(title: "t", privacy: "unlisted"), pYoutube,
                               CliMeta(), pd(), "2026-12-25T16:30:00Z")
    check pl.skipReason != "" and "public" in pl.skipReason and pl.publishAt == ""
  test "invalid privacy raises":
    expect ValueError:
      discard buildPayload(PostSection(title: "t", privacy: "friends"), pYoutube, CliMeta(), pd(), "")

suite "buildPayload tiktok / instagram":
  test "tiktok scheduled private stays private, no skip":
    let (pl, _) = buildPayload(PostSection(title: "t"), pTiktok, CliMeta(), pd(), "2026-12-25T16:30:00Z")
    check pl.skipReason == "" and pl.privacy == prPrivate
  test "tiktok caption with hashtags":
    let sec = PostSection(title: "T", description: "D", tags: @["#a", "b c!", ""])
    let (pl, _) = buildPayload(sec, pTiktok, CliMeta(), pd(), "")
    check pl.caption == "T\n\nD\n\n#a #bc"
    check pl.tags.len == 0
    let sec2 = PostSection(title: "T", description: "D", tags: @["a"], tagsMode: "none")
    check buildPayload(sec2, pTiktok, CliMeta(), pd(), "").payload.caption == "T\n\nD"
  test "tiktok caption trimmed, emoji counts two":
    let sec = PostSection(title: "T", description: repeat("😀", 1500), tags: @["a", "b"])
    let (pl, w) = buildPayload(sec, pTiktok, CliMeta(), pd(), "")
    check utf16Len(pl.caption) <= 2200
    check pl.caption.endsWith("#a #b")
    check w.len == 1
  test "instagram privacy rules":
    var (pl, _) = buildPayload(PostSection(title: "t"), pInstagram, CliMeta(), pd(), "")
    check "--privacy public" in pl.skipReason
    check "[post.instagram] privacy = \"public\"" in pl.skipReason
    (pl, _) = buildPayload(PostSection(title: "t"), pInstagram, CliMeta(privacy: "public"), pd(), "")
    check pl.skipReason == "" and pl.notes.anyIt("always public" in it)
  test "instagram hashtag cap":
    var tags: seq[string]
    for i in 1..35: tags.add "tag" & $i
    let (pl, w) = buildPayload(PostSection(title: "t", tags: tags, privacy: "public"),
                               pInstagram, CliMeta(), pd(), "")
    check pl.caption.count('#') == 30
    check w.len == 1
  test "no rendered output contains placeholders":
    let sec = PostSection(title: "${NOPE}", description: "${CHAPTER} x ${HOOK}")
    for p in [pYoutube, pTiktok, pInstagram]:
      let (pl, _) = buildPayload(sec, p, CliMeta(privacy: "public"), pd(), "")
      check "${" notin pl.title and "${" notin pl.description and "${" notin pl.caption
  test "utf16Len":
    check utf16Len("a😀") == 3

suite "loadPlaceholderData":
  let now = dateTime(2026, mDec, 11, 10, 0, 0, zone = utc())
  test "clips json, hook, chapter":
    let d = tmpDir("hc_meta1")
    let clip = d / "clip.mp4"
    writeFile(d / "clips.json", """{"source":"x","clip_count":3,"clips":[
      {"rank":1,"start_ms":0,"end_ms":1000,"text":"One."},
      {"rank":2,"start_ms":75000,"end_ms":80000,"text":"Intro words. Why does this matter? Because."},
      {"rank":3,"start_ms":90000,"end_ms":91000,"text":"Three."}]}""")
    writeFile(d / "ch.json", """[{"startMs":0,"endMs":60000,"title":"Intro","source":"scene","score":1},
      {"startMs":60000,"endMs":120000,"title":"Deep dive","source":"scene","score":1}]""")
    let (data, w) = loadPlaceholderData(clip, d / "clips.json", 2, d / "ch.json", now = now)
    check w.len == 0
    check data.chapter == "Deep dive"
    check data.hook == "Why does this matter?"
    check data.transcript.startsWith("Intro words.")
    check data.videoTitle == "clip" and data.filename == "clip.mp4"
    check data.date == "2026-12-11" and data.clipIndex == "2"
    # no timing -> first chapter
    let (d2, _) = loadPlaceholderData(clip, "", 0, d / "ch.json", now = now)
    check d2.chapter == "Intro" and d2.clipIndex == ""
  test "long transcript trimmed at word boundary":
    let d = tmpDir("hc_meta2")
    var txt = ""
    for i in 1..80: txt.add "word" & $i & " "
    writeFile(d / "clips.json", """{"clips":[{"rank":1,"start_ms":0,"end_ms":1,"text":"""" & txt & """"}]}""")
    let (data, _) = loadPlaceholderData(d / "c.mp4", d / "clips.json", 1, now = now)
    check data.transcript.endsWith("...")
    check data.transcript.len <= 203
    check not data.transcript.endsWith("wor...")
  test "srt and chapters sidecars":
    let d = tmpDir("hc_meta3")
    writeFile(d / "c.srt", "1\n00:00:00,000 --> 00:00:02,000\nHello there\n\n2\n00:00:02,000 --> 00:00:04,000\nfriend\n")
    writeFile(d / "c_chapters.json", """[{"startMs":0,"endMs":10,"title":"Side","source":"scene","score":1}]""")
    let (data, _) = loadPlaceholderData(d / "c.mp4", now = now)
    check data.transcript == "Hello there friend"
    check data.chapter == "Side"
    let (e, _) = loadPlaceholderData(tmpDir("hc_meta4") / "z.mp4", now = now)
    check e.transcript == "" and e.chapter == "" and e.hook == ""
  test "malformed json warns":
    let d = tmpDir("hc_meta5")
    writeFile(d / "clips.json", "{not json SECRET")
    writeFile(d / "ch.json", "nope SECRET")
    let (data, w) = loadPlaceholderData(d / "c.mp4", d / "clips.json", 1, d / "ch.json", now = now)
    check w.len == 2
    check data.transcript == "" and data.chapter == ""
    check not w.anyIt("SECRET" in it)
