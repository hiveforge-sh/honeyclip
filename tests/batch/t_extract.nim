import std/[unittest, strutils]
import transcript/extract
import transcript/types

suite "whisper output parsing":
  test "ndjson two words":
    let t = parseWhisperOutput("{\"start\":260,\"end\":350,\"text\":\"Hello\"}\n{\"start\":350,\"end\":900,\"text\":\" world\"}")
    check t.words.len == 2
    check t.words[0].text == "Hello"
    check t.words[0].startMs == 260
    check t.words[0].endMs == 350
    check t.words[1].text == "world"
    check t.words[1].endMs == 900
    check t.words[1].confidence == 0.5

  test "ndjson blank lines and trailing newline":
    let t = parseWhisperOutput("\n{\"start\":260,\"end\":350,\"text\":\"Hello\"}\n\n{\"start\":350,\"end\":900,\"text\":\" world\"}\n\n")
    check t.words.len == 2

  test "ndjson non-speech marker":
    let t = parseWhisperOutput("{\"start\":0,\"end\":100,\"text\":\"[MUSIC]\"}")
    check t.words.len == 1
    check t.words[0].isNonSpeech
    check t.words[0].label == "music"

  test "ndjson empty text skipped":
    let t = parseWhisperOutput("{\"start\":0,\"end\":100,\"text\":\"  \"}\n{\"start\":100,\"end\":200,\"text\":\"a\"}")
    check t.words.len == 1

  test "legacy transcription document":
    let t = parseWhisperOutput("{\"transcription\":[{\"text\":\"Hi\",\"offsets\":{\"from\":0,\"to\":500}}]}")
    check t.words.len == 1
    check t.words[0].text == "Hi"
    check t.words[0].endMs == 500

  test "garbage raises":
    expect ValueError:
      discard parseWhisperOutput("garbage{")
    try:
      discard parseWhisperOutput("garbage{")
    except ValueError as e:
      check "whisper" in e.msg

  test "empty output is an empty transcript (WR-12)":
    # The whisper filter writes nothing for music-only or silent audio.
    check parseWhisperOutput("").words.len == 0
    check parseWhisperOutput("  \n\n").words.len == 0
