import std/unittest
import exportkinds

suite "exportkinds":
  test "NLE extensions":
    check outputExtFor("premiere") == ".xml"
    check outputExtFor("resolve-fcp7") == ".xml"
    check outputExtFor("final-cut-pro") == ".fcpxml"
    check outputExtFor("resolve") == ".fcpxml"
    check outputExtFor("shotcut") == ".mlt"
    check outputExtFor("kdenlive") == ".kdenlive"
    check outputExtFor("v1") == ".v1"
    check outputExtFor("v2") == ".v2"
    check outputExtFor("v3") == ".v3"
    check outputExtFor("final-cut-pro:version=10") == ".fcpxml"

  test "containers and defaults":
    check outputExtFor("mp4") == ".mp4"
    check outputExtFor("MOV") == ".mov"
    check outputExtFor("mkv") == ".mkv"
    check outputExtFor("") == ""
    check outputExtFor("default") == ""
    check outputExtFor("../evil") == ""

  test "predicates":
    check isNleKind("premiere")
    check not isNleKind("mp4")
    check not isNleKind("default")
    check not isNleKind("clip-sequence")
    for c in ["mp4", "mov", "mkv", "avi", "m4v", "webm", "ts"]:
      check isVideoContainer(c)
    check not isVideoContainer("premiere")
    check isMultiFileKind("clip-sequence")
    check not isMultiFileKind("premiere")
    check not isMultiFileKind("mp4")
