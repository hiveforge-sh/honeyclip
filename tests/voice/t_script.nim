import std/[unittest, strutils, os, sequtils]
import ../../src/voice/script

suite "timestamps":
  test "formats":
    check parseTimestampMs("00:00:01,500") == 1500
    check parseTimestampMs("00:00:01.500") == 1500
    check parseTimestampMs("01:02:03.004") == 3723004
    check parseTimestampMs("02:03.5") == 123500
    check parseTimestampMs("00:01.05") == 1050
    check parseTimestampMs("abc") == -1
    check parseTimestampMs("-00:00:01,000") == -1

suite "markup":
  test "tags":
    check stripCueMarkup("<i>Hi</i> <b>there</b>") == "Hi there"
    check stripCueMarkup("<v Speaker1>Hello") == "Hello"
    check stripCueMarkup("<c.yellow>x</c>") == "x"
    check stripCueMarkup("a <00:00:01.000>b") == "a b"
    check stripCueMarkup("{\\an8}Top") == "Top"
  test "entities":
    check stripCueMarkup("Tom &amp; Jerry&nbsp;&lt;3&gt; &quot;q&quot;") == "Tom & Jerry <3> \"q\""
  test "export artifacts":
    check stripCueMarkup("- Speaker 2: Hi there") == "Hi there"
    check stripCueMarkup("maybe[?] yes") == "maybe yes"
    check stripCueMarkup("  a \t b  ") == "a b"

suite "srt":
  test "bom crlf":
    let s = "\xEF\xBB\xBF1\r\n00:00:01,000 --> 00:00:02,000\r\nHello\r\nworld\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,500\r\nBye\r\n"
    let l = parseSrt(s)
    check l.len == 2
    check l[0].startMs == 1000 and l[0].endMs == 2000 and l[0].text == "Hello world"
    check l[1].startMs == 3000 and l[1].endMs == 4500
  test "tolerant":
    let l = parseSrt("00:00:01,000   -->   00:00:02,000\nA\n\n\n\n2\n00:00:03,000 --> 00:00:04,000\nB")
    check l.len == 2
    check parseSrt("1\r00:00:01,000 --> 00:00:02,000\rA\r\r2\r00:00:03,000 --> 00:00:04,000\rB").len == 2
  test "skips bad cues":
    let l = parseSrt("1\n00:00:01,000 --> 00:00:02,000\n\n\n2\nxx --> 00:00:02,000\nBad\n\n3\n00:00:05,000 --> 00:00:06,000\nGood")
    check l.len == 1
    check l[0].text == "Good"
  test "sorted and stable":
    let l = parseSrt("1\n00:00:05,000 --> 00:00:06,000\nlate\n\n2\n00:00:01,000 --> 00:00:02,000\nfirst\n\n3\n00:00:01,000 --> 00:00:02,000\nsecond")
    check l.len == 3
    check l[0].text == "first" and l[1].text == "second" and l[2].text == "late"
  test "export style":
    let l = parseSrt("1\n00:00:00,000 --> 00:00:01,000\n- Speaker 1: hello world[?]\n")
    check l[0].text == "hello world"
  test "fixture":
    let l = parseSrt(readFile("tests/fixtures/voice_sample.srt"))
    check l.len == 3
    check l[0].startMs == 0 and l[1].startMs == 3000 and l[2].startMs == 6000
    check l[0].text == "Hello and welcome"
    check l[2].text == "Third cue, over two lines."

suite "vtt":
  test "header notes ids settings":
    let v = "WEBVTT - hi\n\nNOTE c\n\nSTYLE\n::cue {}\n\nREGION\nid:a\n\nid1\n00:01.000 --> 00:02.000 align:start position:10%\n<v Speaker1>Hello\n\n00:03.000 --> 00:04.000\nBye"
    let l = parseVtt(v)
    check l.len == 2
    check l[0].startMs == 1000 and l[0].endMs == 2000 and l[0].text == "Hello"
    check l[1].text == "Bye"
  test "fixture":
    let l = parseVtt(readFile("tests/fixtures/voice_sample.vtt"))
    check l.len == 3
    check l[0].text == "Hello and welcome"
    check l[1].text == "This is the second cue."
    check l[1].startMs == 3000

suite "transcript json":
  test "basic":
    let l = parseTranscriptJson("""{"captions":[{"text":"Hi[?]","start_ms":0,"end_ms":900},{"text":"Bye","start_ms":2000}]}""")
    check l.len == 2
    check l[0].text == "Hi"
    check l[1].endMs == -1
  test "errors":
    expect ValueError: discard parseTranscriptJson("""{"words":[]}""")
    expect ValueError: discard parseTranscriptJson("""{"captions":[]}""")
    expect ValueError: discard parseTranscriptJson("not json")
    try:
      discard parseTranscriptJson("""{"words":[]}""")
    except ValueError as e:
      check "captions" in e.msg
  test "fixture":
    let l = parseTranscriptJson(readFile("tests/fixtures/voice_sample.json"))
    check l.len == 3
    check l[0].text == "Hello and welcome"
    check l[2].startMs == 6000

suite "txt":
  test "paragraphs":
    let l = parseTxt("Para one line1\nline2.\n\n\nPara two.")
    check l.len == 2
    check l[0].text == "Para one line1 line2."
    check l[1].text == "Para two."
    check l[0].startMs == -1
    check parseTxt("  \n\n \t\n").len == 0

suite "detect":
  test "extension and sniff":
    check detectFormat("a.SRT", "") == sfSrt
    check detectFormat("a.vtt", "") == sfVtt
    check detectFormat("a.json", "") == sfJson
    check detectFormat("a.txt", "") == sfTxt
    check detectFormat("a.dat", "WEBVTT\n") == sfVtt
    check detectFormat("a.dat", "1\n00:00:01,000 --> 00:00:02,000\nx") == sfSrt
    check detectFormat("a.dat", "{\"captions\":[]}") == sfJson
    check detectFormat("a.dat", "hello") == sfTxt
  test "media":
    for e in [".mp4", ".MKV", ".mov", ".webm", ".avi", ".m4v", ".mp3", ".wav",
              ".m4a", ".flac", ".aac", ".ogg", ".opus"]:
      check isMediaPath("x" & e)
    for e in [".srt", ".txt", ".json"]:
      check not isMediaPath("x" & e)
  test "loadScript":
    try:
      discard loadScript("movie.mp4")
      check false
    except ValueError as e:
      check "honeyclip transcript" in e.msg
    let (f, l) = loadScript("tests/fixtures/voice_sample.json")
    check f == sfJson and l.len == 3
    let big = "tests/voice/_big.txt"
    writeFile(big, repeat('a', maxScriptBytes + 1))
    defer: removeFile(big)
    expect ValueError: discard loadScript(big)
    let empty = "tests/voice/_empty.txt"
    writeFile(empty, "  \n")
    defer: removeFile(empty)
    try:
      discard loadScript(empty)
      check false
    except ValueError as e:
      check "no speakable text" in e.msg

suite "split units":
  test "timed keeps cues":
    let lines = parseSrt(readFile("tests/fixtures/voice_sample.srt"))
    let u = splitUnits(lines, sfSrt, 10)
    check u.len == 3
    check u[1].startMs == 3000 and u[1].gapMs == 0
    check u[2].text == lines[2].text
  test "txt sentence split":
    let para = "First sentence here. Second one is here? Third one now! Fourth and last."
    let lines = @[ScriptLine(startMs: -1, endMs: -1, text: para),
                  ScriptLine(startMs: -1, endMs: -1, text: "Next para.")]
    let u = splitUnits(lines, sfTxt, 25)
    check u.len == 5
    for x in u: check x.startMs == -1
    for x in u[0 .. 3]: check x.text.len <= 25
    check u[0].gapMs == 0
    check u[1].gapMs == 150
    check u[3].gapMs == 150
    check u[4].gapMs == 400
    check u[4].lineIdx == 1
  test "long sentence hard split":
    let s = "word ".repeat(20).strip()
    let u = splitUnits(@[ScriptLine(startMs: -1, endMs: -1, text: s)], sfTxt, 30)
    check u.len > 1
    for x in u: check x.text.len <= 30
    check u.mapIt(it.text).join(" ") == s
  test "fixture and newlines":
    let l = parseTxt(readFile("tests/fixtures/voice_sample.txt"))
    let u = splitUnits(l, sfTxt, 500)
    check u.len >= 2
    for x in u:
      check x.text.len <= 500
      check '\n' notin x.text
