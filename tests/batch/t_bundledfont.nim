## Phase 30 D-04: the bundled Liberation Sans Bold caption font is pinned by
## sha256 and resolved beside the binary (or the dev tree's assets/fonts);
## missing or altered files are clear errors.

import std/[unittest, os, strutils]
import render/[bundledfont, fontname]
import checksums/sha2

let repo = getAppDir().parentDir.parentDir   # tests/batch -> repo root
let asset = repo / "assets" / "fonts" / BundledFontName

proc sha256Of(path: string): string =
  var ctx = initSha_256()
  ctx.update(readFile(path))
  ($ctx.digest()).toLowerAscii

let tmp = getTempDir() / "honeyclip t_bundledfont"
removeDir(tmp)
createDir(tmp)

suite "bundled caption font":
  test "asset matches the pinned sha256":
    check fileExists(asset)
    check BundledFontSha256.len == 64
    check sha256Of(asset) == BundledFontSha256

  test "license file is OFL 1.1":
    let lic = repo / "assets" / "fonts" / BundledFontLicenseName
    check fileExists(lic)
    check "SIL OPEN FONT LICENSE Version 1.1" in readFile(lic)

  test "family name is Liberation Sans":
    check fontFamilyName(asset) == "Liberation Sans"

  test "dev tree dirs reach assets/fonts":
    let dirs = bundledFontDirs()
    check repo / "assets" / "fonts" in dirs
    let (p, err) = bundledFontPath()
    check err == ""
    check p.len > 0 and fileExists(p)

  test "first dir with the file wins":
    let d = tmp / "with font"
    createDir(d)
    copyFile(asset, d / BundledFontName)
    let (p, err) = bundledFontPathIn(@[tmp / "nope", d])
    check err == ""
    check p == d / BundledFontName

  test "missing font names file, dirs and --font":
    let e = tmp / "empty dir"
    createDir(e)
    let (p, err) = bundledFontPathIn(@[e])
    check p == ""
    check "LiberationSans-Bold.ttf" in err
    check e in err
    check "--font" in err

  test "altered font is refused by sha256":
    let d = tmp / "bad font"
    createDir(d)
    writeFile(d / BundledFontName, "not the pinned font")
    let (p, err) = bundledFontPathIn(@[d])
    check p == ""
    check "sha256" in err
    check d / BundledFontName in err

  test "honeyclip.nimble pins the same sha256":
    let nimble = readFile(repo / "honeyclip.nimble")
    check "CaptionFontSha256 = \"" & BundledFontSha256 & "\"" in nimble

removeDir(tmp)
