import std/[unittest, strutils]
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
