---
phase: 25-batch-and-brand-repair
plan: 05
subsystem: batch-templates
tags: [templates, toml, brand, defaults]
requires: []
provides: [flattenSubtables, quoteNumericEngage, applyBrandDefaults, resolveBrandPaths, CaptionStyleConfig.enabled]
affects: [src/batch/templates.nim]
key-files:
  modified: [src/batch/templates.nim]
  created: [tests/batch/t_templates.nim]
decisions:
  - "flattenPostSubtables kept as wrapper over generalised flattenSubtables(text, parent)"
  - "0 cannot be requested for watermark scale/opacity/offsets (defaults substitute)"
metrics:
  tasks: 2
  completed: 2026-12-11
---

# Phase 25 Plan 05: Template brand loading Summary

Batch templates now load [brand.watermark]/[brand.introOutro]/[brand.captionStyle] headers, the inline form, and mixed brand+post files, with real watermark defaults, template-relative brand paths, and integer `engage`.

## What changed
- `flattenSubtables(text, parent)` generalises the post flatten; `loadTemplate` chains `quoteNumericEngage` -> post -> brand flatten before decode.
- `CaptionStyleConfig.enabled` added (captions off unless true).
- `applyBrandDefaults` (scale 0.1, opacity 1.0, offsets 10, position bottom-right) and `resolveBrandPaths` (relative -> template dir, absolute kept) run after decode.
- toArgs and validateTemplate untouched (owned by later plans).

## Tests
tests/batch/t_templates.nim (10 tests) and tests/social/t_template_post.nim (5 tests) pass.

## Deviations from Plan
Both tasks' source changes were committed together in one commit (they touch the same file and were implemented in one pass) rather than two. No behavioural deviations.

## Self-Check: PASSED
