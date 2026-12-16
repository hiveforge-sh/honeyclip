# Third-party notices

honeyclip's own code is released under the Unlicense (see LICENSE). The
honeyclip binary and the bundled `ffmpeg-hc` program are built from the
third-party components below. Most are linked statically, so their notices
apply to the binaries even though no separate library files ship.

Versions are the pins in honeyclip.nimble. Each component's full license text
is in its upstream source tarball (the file named in each section).

## FFmpeg 8.0.1

- License: built with `--enable-gpl --enable-version3`, so the FFmpeg
  libraries in honeyclip and the `ffmpeg-hc` program are distributed under the
  GNU General Public License, version 3 or later (FFmpeg's own code is
  LGPL 2.1+ / GPL 2+; see COPYING.* and LICENSE.md in the source).
- Upstream: https://ffmpeg.org/
- Copyright (C) 2000-2025 the FFmpeg developers.
- Modified: patches/ffmpeg.patch in this repository (whisper filter options).

## x264 (commit 32c3b801191522961102d4bea292cdb61068d0dd)

- License: GNU General Public License, version 2 or later (COPYING).
- Upstream: https://code.videolan.org/videolan/x264
- Copyright (C) 2003-2025 x264 project.

## x265 4.1 (when built; on by default)

- License: GNU General Public License, version 2 or later (COPYING).
- Upstream: https://bitbucket.org/multicoreware/x265_git
- Copyright (C) 2013-2020 MulticoreWare, Inc.

## libass 0.17.5

- License: ISC License (COPYING).
- Upstream: https://github.com/libass/libass
- Copyright (C) 2006-2016 libass contributors.

## FreeType 2.15.0

- License: used under the FreeType License (FTL, docs/FTL.TXT). FreeType is
  dual-licensed under the FTL or GPL v2 or later (LICENSE.TXT).
- Upstream: https://freetype.org/
- Copyright (C) 1996-2026 by David Turner, Robert Wilhelm, and Werner
  Lemberg (source headers); FTL text copyright 1996-2002, 2006 by the same.

Portions of this software are copyright (C) 2026 The FreeType Project
(www.freetype.org). All rights reserved.

## HarfBuzz 15.2.0

- License: "Old MIT" license (COPYING).
- Upstream: https://github.com/harfbuzz/harfbuzz
- Copyright (C) 2010-2022 Google, Inc., and the other holders listed in
  COPYING (Ebrahim Byagowi, Facebook, Inc., Mozilla Foundation, Codethink
  Limited, Nokia Corporation, Keith Stribley, Martin Hosken and SIL
  International, and others).

## GNU FriBidi 1.0.18

- License: GNU Lesser General Public License, version 2.1 or later (COPYING).
- Upstream: https://github.com/fribidi/fribidi
- Copyright (C) 2004 Sharif FarsiWeb, Inc; Copyright (C) 2001, 2002 Behdad
  Esfahbod; and the authors listed in AUTHORS.

## zlib 1.3.2

- License: zlib license (LICENSE).
- Upstream: https://zlib.net/
- (C) 1995-2026 Jean-loup Gailly and Mark Adler.

## Liberation Sans Bold (liberation-fonts 2.1.5)

- License: SIL Open Font License, Version 1.1. The license text ships beside
  the font as LICENSE-LiberationFonts-OFL.txt.
- Upstream: https://github.com/liberationfonts/liberation-fonts
- File: LiberationSans-Bold.ttf, shipped unmodified beside the binary as the
  default caption font. Provenance and checksums: assets/fonts/PROVENANCE.txt.

## Other codec libraries linked into honeyclip and ffmpeg-hc

| Component | Version | License (file) | Upstream | Copyright |
|-----------|---------|----------------|----------|-----------|
| libvpx | 1.15.2 | BSD 3-Clause (LICENSE, plus PATENTS) | https://chromium.googlesource.com/webm/libvpx | Copyright (c) 2010, The WebM Project authors |
| SVT-AV1 | 3.1.0 | BSD 3-Clause Clear (LICENSE.md, plus PATENTS.md) | https://gitlab.com/AOMediaCodec/SVT-AV1 | Copyright (c) 2019, 2021 Alliance for Open Media |
| dav1d | 1.5.2 | BSD 2-Clause (COPYING) | https://code.videolan.org/videolan/dav1d | Copyright (c) 2018-2025, VideoLAN and dav1d authors |
| Opus | 1.6 | BSD 3-Clause (COPYING) | https://opus-codec.org/ | Copyright 2001-2023 Xiph.Org, Skype Limited, Octasic, and others |
| LAME | 3.100 | GNU Library General Public License, version 2 or later (COPYING) | https://lame.sourceforge.io/ | Copyright (c) 1999 Mark Taylor and the LAME developers |
| whisper.cpp | 1.8.2 | MIT (LICENSE) | https://github.com/ggml-org/whisper.cpp | Copyright (c) 2023-2024 The ggml authors |
| nv-codec-headers | 13.0.19.0 | MIT (header notices) | https://github.com/FFmpeg/nv-codec-headers | Copyright (c) 2010-2024 NVIDIA Corporation |
| libfacedetection | 3.0 | BSD 3-Clause (LICENSE) | https://github.com/ShiqiYu/libfacedetection | Copyright (c) 2015-2019, Shiqi Yu |
| ONNX Runtime | 1.30.1 | MIT (LICENSE); loaded at run time, not linked | https://github.com/microsoft/onnxruntime | Copyright (c) Microsoft Corporation |

## GPL components and source

The honeyclip binary and the `ffmpeg-hc` program contain x264 and x265, which
are licensed under the GNU General Public License, version 2 or later, and
FFmpeg built with `--enable-gpl`. `ffmpeg-hc` is such a program: it is the
FFmpeg command-line tool built from the same tree.

The corresponding source for a release is:

- the pinned upstream source tarballs listed in honeyclip.nimble (URL and
  SHA-256 for each package), and
- the patches/ directory and build recipe (honeyclip.nimble) in this
  repository, at the tag of that release.

On Windows releases, the MinGW-w64 GCC runtime DLLs shipped beside
`ffmpeg-hc.exe` (libgcc_s_seh-1, libstdc++-6, libwinpthread-1 and, when
present, libgomp-1 and libdl) come from the MinGW-w64 toolchain that built the
release and are covered by their own licenses (GCC Runtime Library Exception,
MinGW-w64 runtime licenses).
