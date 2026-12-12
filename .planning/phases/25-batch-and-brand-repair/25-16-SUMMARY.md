---
phase: 25-batch-and-brand-repair
plan: 16
subsystem: tests
tags: [e2e, brand, watermark, captions, success-criterion-2]
requires: [25-01, 25-09, 25-14]
key-files:
  created: [tests/batch_e2e/test_brand.py]
requirements: [BRAND-01, BRAND-02, BRAND-03, BRAND-04]
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 16: Brand E2E Summary

`tests/batch_e2e/test_brand.py` runs real batches and checks the output media itself (pixels via `region_rgb`, streams and duration via ffprobe) for watermark, intro/outro, caption presets and every brand sub-field.

## Results
`python tests/test_batch.py -k BrandTests`: 13 tests ran, 0 skipped, all OK (BrandTests 8, CaptionBrandTests 4, FullFieldBrandTests 1). Caption and full-field tests executed (model and Arial present).

## Tasks
All three tasks live in one file and share one commit (8fa90e36).

## Deviations from Plan
- **Caption diff metric**: `caption_diff` compares 16 column tiles per band and takes the worst tile. A whole-band mean averaged a small caption down to about 21, under the 25 threshold, although captions were plainly burned.
- **`first_caption_time`** is a `BatchTestBase` method in the harness, not a module function; the tests call `self.first_caption_time`.
- **`test_caption_style_bogus`** first produces a real transcript JSON and passes `-t`, because `caption burn` rejects a video input without a transcript before it validates `--style`.
- **Intro colour check** uses g > 40 (ffmpeg "green" is 0,128,0, about g = 64), not g > 100.
- **FullFieldBrandTests uses a 1280x720 source**, not 320x240. Reason: the caption bottom margin is an absolute 150 px (preset default, sized for 1080p). On 320x240 `position = "bottom"` captions land at the top of the frame, over the watermark. Logo checks keep the same offsets; the top-right blue check moved to x = 900.
- No product code changed. Watermark opacity 0.8 was verified correct (b about 50 on plain blue).

## Observation (not fixed, out of scope)
Caption `marginBottom` (150) is in absolute pixels and is not scaled to the frame height, so captions on low-resolution clips sit far from the bottom edge. Worth a follow-up.

## Self-Check: PASSED
