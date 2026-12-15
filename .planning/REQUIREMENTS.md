# Requirements: honeyclip v2.0

**Defined:** 2026-02-05
**Core Value:** Surface the most engaging moments from any video with a single command — transcript with engagement scores, suggested clips, and speaker-centered reframing.

## v2.0 Requirements

Requirements for v2.0 major release. Full OpusClip feature parity with local-first AI and optional social publishing.

### Batch Processing

- [x] **BATCH-01**: User can create TOML template files defining processing settings
- [x] **BATCH-02**: User can process entire folder with single command using template
- [x] **BATCH-03**: User sees progress reporting (file X/N, percentage, ETA)
- [x] **BATCH-04**: User can resume failed batch jobs without reprocessing completed files
- [x] **BATCH-05**: Batch processing utilizes multiple CPU cores in parallel

### Chapter Detection

- [x] **CHAP-01**: User can auto-detect chapter boundaries from scene changes
- [x] **CHAP-02**: User can generate chapters at high-engagement peaks
- [x] **CHAP-03**: User can export chapters as MP4 metadata
- [x] **CHAP-04**: User can export chapters as NLE markers (FCP, Premiere, etc.)

### Preview Generation

- [x] **PREV-01**: User can generate 720p proxy preview of any video
- [x] **PREV-02**: Preview generation runs 2-3x faster than realtime (measured 8.5x: 60 s 4K → 720p in 7.09 s, CPU ultrafast, 2026-12-15)

### GPU Acceleration

- [x] **GPU-01**: Face detection uses CUDA on Linux when available
- [x] **GPU-02**: Face detection uses Metal on macOS when available
- [x] **GPU-03**: System automatically falls back to CPU when GPU unavailable

### Memory Optimization

- [x] **MEM-01**: Frame buffer pooling prevents allocation overhead for 4K+ content
- [x] **MEM-02**: Bounded decode queue prevents OOM on large files

### Virality Score

- [x] **VIRAL-01**: User sees engagement score (0-100) for each detected clip
- [x] **VIRAL-02**: Score breakdown shows hook, flow, value, trend components
- [x] **VIRAL-03**: Clips are sorted/ranked by virality score in output

### Brand Templates

- [x] **BRAND-01**: User can define brand template with logo watermark position
- [x] **BRAND-02**: User can define intro/outro clips to prepend/append
- [x] **BRAND-03**: User can save caption styling presets (font, color, position)
- [x] **BRAND-04**: Brand template applies consistently across batch processing

### AI B-Roll

- [x] **BROLL-01**: User can auto-detect B-roll insertion points in timeline
- [x] **BROLL-02**: User can generate B-roll locally via ComfyUI integration
- [x] **BROLL-03**: User can generate B-roll via API (Gemini or similar)
- [x] **BROLL-04**: Generated B-roll auto-inserts at detected points

### AI Audio Enhancement

- [x] **AUDIO-01**: User can enhance audio quality (noise reduction, normalization)
- [x] **AUDIO-02**: Audio enhancement works with local models when available
- [x] **AUDIO-03**: Audio enhancement falls back to API (ElevenLabs/Artlist) when configured

### AI Voice-over

- [x] **VOICE-01**: User can generate voice-over narration from text/transcript
- [x] **VOICE-02**: Voice-over uses local TTS engine
- [x] **VOICE-03**: User can select voice style/model for generation

### Social Posting

- [x] **SOCIAL-01**: User can upload clips directly to YouTube via API
- [x] **SOCIAL-02**: User can upload clips directly to TikTok via API
- [x] **SOCIAL-03**: User can upload clips directly to Instagram Reels via API
- [x] **SOCIAL-04**: User can schedule posts for future publishing
- [x] **SOCIAL-05**: Upload includes metadata (title, description, tags) from template

## Future Requirements

Deferred to post-v2.0. Tracked but not in current roadmap.

### Advanced AI

- **ADV-01**: Natural language clip search ("find moments where speaker mentions X")
- **ADV-02**: Emotion detection from facial expressions
- **ADV-03**: Voice tone/sentiment analysis
- **ADV-04**: Folder watch mode (auto-process new files)

### Collaboration

- **COLLAB-01**: Team workspace for shared projects
- **COLLAB-02**: Project sharing/export

## Out of Scope

Explicitly excluded. Documented to prevent scope creep.

| Feature | Reason |
|---------|--------|
| Cloud engagement scoring | Core analysis must remain local-only |
| Historical virality prediction | No training data available |
| Real-time processing | Batch processing sufficient |
| Mobile app | CLI tool only |
| GUI wrapper | CLI-first, users wanting GUI use NLEs |
| Distributed batch processing | Single-machine only, users can orchestrate externally |

## Traceability

Which phases cover which requirements. Updated during roadmap creation.

| Requirement | Phase | Status |
|-------------|-------|--------|
| GPU-01 | Phase 26 (gap from 15) | Complete (Windows CUDA verified; Linux CUDA UAT pending) |
| GPU-02 | Phase 26 (gap from 15) | Complete (CoreML on Apple Silicon UAT pending) |
| GPU-03 | Phase 26 (gap from 15) | Complete |
| MEM-01 | Phase 26 (gap from 15) | Complete |
| MEM-02 | Phase 26 (gap from 15) | Complete |
| BATCH-01 | Phase 25 (gap from 16/19) | Complete |
| BATCH-02 | Phase 25 (gap from 16/19) | Complete |
| BATCH-03 | Phase 25 (gap from 16/19) | Complete |
| BATCH-04 | Phase 25 (gap from 16/19) | Complete |
| BATCH-05 | Phase 16 | Complete |
| VIRAL-01 | Phase 17 | Complete |
| VIRAL-02 | Phase 17 | Complete |
| VIRAL-03 | Phase 17 | Complete |
| CHAP-01 | Phase 18 | Complete |
| CHAP-02 | Phase 18 | Complete |
| CHAP-03 | Phase 18 | Complete |
| CHAP-04 | Phase 18 | Complete |
| BRAND-01 | Phase 25 (gap from 16/19) | Complete |
| BRAND-02 | Phase 25 (gap from 16/19) | Complete |
| BRAND-03 | Phase 25 (gap from 16/19) | Complete |
| BRAND-04 | Phase 25 (gap from 16/19) | Complete |
| PREV-01 | Phase 20 | Complete |
| PREV-02 | Phase 20 | Complete (measured 8.5x realtime at v2.0 audit) |
| BROLL-01 | Phase 21 | Complete |
| BROLL-02 | Phase 21 | Complete |
| BROLL-03 | Phase 21 | Complete |
| BROLL-04 | Phase 21 | Complete |
| AUDIO-01 | Phase 22 | Complete |
| AUDIO-02 | Phase 22 | Complete |
| AUDIO-03 | Phase 22 | Complete |
| VOICE-01 | Phase 23 | Complete |
| VOICE-02 | Phase 23 | Complete |
| VOICE-03 | Phase 23 | Complete |
| SOCIAL-01 | Phase 24 | Complete |
| SOCIAL-02 | Phase 24 | Complete |
| SOCIAL-03 | Phase 24 | Complete |
| SOCIAL-04 | Phase 24 | Complete |
| SOCIAL-05 | Phase 24 | Complete |

**Coverage:**
- v2.0 requirements: 38 total
- Mapped to phases: 38
- Unmapped: 0

---
*Requirements defined: 2026-02-05*
*Last updated: 2026-12-15 at v2.0 milestone close*
