# Research Brief: macOS-Native Lossless Video Cutter

**Generated:** 2026-07-09
**Agents:** 0 codebase, 3 web
**Sources consulted:** ~35 unique URLs/repos

## Summary
Lossless cutting on macOS is best served by invoking the ffmpeg CLI via Swift `Process` — not AVFoundation's `AVAssetExportPresetPassthrough`, which masks non-keyframe starts with edit lists that ffmpeg/VLC render wrong. Frame-exact "smart cut" (re-encode boundary GOP + concat copied middle) is a proven but genuinely fragile technique: reliable on H.264 (IDR-only), fragile on H.265 (CRA/BLA/RASL leading-picture handling), and audio seams remain an unsolved ecosystem-wide problem (AAC priming clicks). No maintained Swift-native lossless cutter exists — every surveyed tool wraps ffmpeg or PyAV — so the design is charting new territory on the platform layer while standing on a well-mapped ffmpeg foundation.

## Key Findings

### Library Landscape
- **Recommended: ffmpeg CLI via Swift `Process`** — stream copy (`-c copy`) is zero-loss; keyframe-snap and timestamp behavior well-documented; every mature smart-cut tool (LosslessCut, VidCutter, avcut) shells out to ffmpeg. No maintained Swift wrapper for the ffmpeg *CLI* exists — plain `Process` is the defensible choice. [confidence: HIGH]
- **Recommended: swift-argument-parser 1.8.0** for the CLI (requires Swift 6; 1.7.1 last for older toolchains). Canonical structure: one SwiftPM package with `CutterCore` library target + `.executableTarget` CLI; Xcode app depends on same local package. [confidence: HIGH]
- **Alternative: SwiftFFmpeg (sunlubo)** — libav* C-API wrapper (FFmpeg 7.1+), "API not guaranteed stable"; other bindings "not production ready". Only if in-process libav control needed. [confidence: MEDIUM]
- **Avoid: AVAssetExportPresetPassthrough** for arbitrary start points — AVFoundation inserts an **edit list** to hide frames between preceding keyframe and requested start. QuickTime/AVPlayer honor it; "most MP4 demuxers don't properly handle edit lists" — ffmpeg/VLC output wrong. No native smart-cut equivalent. [confidence: HIGH]

### Best Practices
- **Keyframe index extraction:** `ffprobe -show_packets -show_entries packet=pts_time,flags` (demux-only, no decode; `flags` contains `K`). Avoid `-skip_frame nokey` (partially decodes) and `-show_frames` (full decode). Direct `stss` atom read conceptually fastest but unbenchmarked — run internal microbenchmark. [source: ffprobe docs, GPAC wiki]
- **Windowed keyframe scanning (LosslessCut):** never scan whole file. `-read_intervals <from>%<to>` around point of interest — ~10s window, retry 60s; error if no keyframe within 60s. Timeline marks populate lazily on scrub/zoom. [source: LosslessCut ffmpeg.ts]
- **Standalone lossless cut recipe:** `-ss <start>` **before** `-i` (resets output ts to 0; `-t`/`-to` relative to seek point), `-c copy`, `-avoid_negative_ts make_zero`. `-i` before `-ss` under `-c copy` produces black/silent lead-in. [source: LosslessCut PR #13]
- **Concat-destined segment recipe:** `-avoid_negative_ts make_non_negative` instead of `make_zero` (make_zero re-anchors each segment, reintroducing join discontinuities); concat pass adds `-fflags +genpts` (fixes non-monotonic DTS at re-encode→copy seam) and `-movflags +faststart`. [source: ffmpeg-formats docs, lossless-cut discussion #1874]
- **H.265 seam compatibility:** set **hev1** encoder tag (in-band SPS/PPS/VPS, splice-tolerant) for re-encoded H.265 in mp4/mov, not **hvc1** (out-of-band, fragile at splices). smartcut adopted in v1.7. [source: bitmovin community, smartcut changelog]
- **ffmpeg discovery:** hardcode-probe `/opt/homebrew/bin/ffmpeg` (Apple Silicon) and `/usr/local/bin/ffmpeg` (Intel) with FileManager. Finder-launched .app gets launchd minimal env — `.zshrc`/`.zprofile` NOT sourced — `Process` won't find ffmpeg on PATH. Fallback: `/bin/zsh -l -c "which ffmpeg"` once at launch. [source: Apple forums #74371]

### Existing Art
- **LosslessCut** (42k stars, active) — reference smart-cut implementation, read from source: `needsSmartCut` checks exact-time keyframe (tolerance < 1e-6) → plain copy; else re-encode from `desiredCutFrom` to next keyframe. Matches **codec** (av1→libsvtav1 remap), **bitrate** (stream bit_rate, fallback size*8/duration, ×1.2), **timebase** (`-video_track_timescale`), passes `-bf <has_b_frames>`. **profile & level explicitly commented out**; **pix_fmt & colorspace never set**. Seam: `encode end = max(desiredCutFrom + frameDuration, losslessCutFrom - frameDuration)`. Single video stream only; segment fully between two keyframes → re-encode whole segment.
- **skeskinen/smartcut** (Python/PyAV; unmaintained Feb 2026, folded into closed-source SMC) — broader codec coverage (h264 baseline→high444, h265 CRA/BLA, VP9, AV1). Version history = bug map: v1.6 HEVC CRA/RASL, v1.3.1 CRA→BLA + h265 memory, v1.5 missing DTS, v2.4.6 h264 level-too-high fix — implies explicit level computation, unlike LosslessCut.
- **avcut** (C, unmaintained) — re-encodes **both** boundary GOPs, manual encoder flags, mkv-only tested.
- **No maintained Swift-native lossless cutter exists.** Platform-layer smart-cut logic must be built from scratch.

### Pitfalls to Avoid
- **AAC audio seam clicks unsolved ecosystem-wide.** Encoder priming (~1024 native / 2112 QuickTime samples) creates clicks/gaps at transcoded seams; mp4 elst gapless signaling unreliably honored. Not fixable by flags (LosslessCut #2356, #1834). **Accepted known limitation.** [confidence: HIGH]
- **H.265 smart cut fundamentally fragile:** RASL leading pictures reference pre-RAP frames, must be dropped when CRA used as splice start; bare CRA at splice risks corruption (CRA→BLA conversion signals broken link). Why h264 (IDR-only) reliable, h265 not.
- **Edit lists silently corrupt cross-player output** — verify output carries no masking elst; `-movflags negative_cts_offsets` alternative for B-frame offsets.
- **DV risk-tiered by profile, not binary:** Profile 5 (DV-only, no HDR10 base) highest-risk; 8.1 (HDR10 base layer) degrades gracefully. Detect via side_data "DOVI configuration record" (dv_profile field).
- **VFR false positives:** r_frame_rate vs avg_frame_rate cheap gate; 23.976fps vs 1/90000 timebase can look VFR. Authoritative: `vfrdet` filter (full decode). Tier: rate mismatch → packet pts/duration variance → vfrdet opt-in.
- **ffmpeg keyframe-snap bug (#1216):** some files cut from keyframe *before* intended one; nudge cut point few frames forward. VP9+mkv ignores start keyframes (#2804 — use mp4 out).
- **Non-AV data streams break concat** (LosslessCut #2525, `mett` streams from Pixel phones) — use `-ignore_unknown`, consider stripping data streams.
- **Swift:** cross-target symbols must be `public` (memberwise inits not implicit); pure SwiftPM app unsigned — Xcode target needed for notarization.
- **AVFoundation seek:** non-zero tolerance buggy (rdar://44904505 — 219s seek w/ 1s tolerance lands at 210s); use `.zero` tolerances, accept perf cost.

## Contradictions & Open Questions
- **Must smart-cut match profile/level/pix_fmt/colorspace?** LosslessCut punts (commented out, works for most h264); smartcut computes level explicitly. DeepWiki claims LosslessCut matches all four — **false per source read**. No definitive checklist exists anywhere. Assessment: match codec+bitrate+timebase+bf, compute level explicitly, set hev1 for h265; validate pix_fmt/colorspace empirically on test corpus.
- **make_zero vs make_non_negative for concat:** concat-workflow guidance says make_non_negative; MEDIUM confidence (trac wiki inaccessible — cert expired/Anubis block; cache-derived). Verify trac.ffmpeg.org/wiki/Seeking + /wiki/Concatenate in a browser.
- **Fastest keyframe-index method:** qualitative ranking HIGH (stss > packet demux > skip_frame nokey > full decode), zero measured benchmarks. Needs project-side microbenchmark on multi-GB files.

## Implications for Design
- ffmpeg CLI via `Process` = cutting engine; AVFoundation only for preview/thumbnails/seek (AVAssetImageGenerator `images(for:)`, `appliesPreferredTrackTransform`, `maximumSize`, `.zero` tolerances).
- One SwiftPM package: `CutterCore` shared by `cutter` CLI + Xcode-signed GUI app.
- Two cut paths + risky-source fallback: keyframe-snap copy; smart cut for frame-exact; HDR/DV5/10-bit/VFR → keyframe-snap + warning.
- ffmpeg discovery via hardcoded Homebrew paths — launch-blocking correctness issue, not nicety.
- Copy LosslessCut's proven seam arithmetic + windowed scanning; add smartcut's level computation + hev1 tag.
- Build codec test corpus (h264 profiles, h265 CRA/BLA, VFR, DV) as acceptance harness.
- UI honesty: smart cut experimental; audio seam clicks = known limitation; "cut audio separately" future mitigation (#1834).

## Sources
- [LosslessCut](https://github.com/mifi/lossless-cut) — smart-cut reference; smartcut.ts/useFfmpegOperations.ts read from source
- [LosslessCut issue #126](https://github.com/mifi/lossless-cut/issues/126) — smart-cut failure modes
- [skeskinen/smartcut](https://github.com/skeskinen/smartcut) — broader-coverage impl; changelog bug map
- [avcut](https://github.com/anyc/avcut) — dual-boundary-GOP alternative
- [Apple Forums #50358](https://developer.apple.com/forums/thread/50358) — AVAssetExportSession edit-list gotcha
- [Apple Forums #81268](https://developer.apple.com/forums/thread/81268) — AAC priming seam problem
- [Apple Forums #74371](https://developer.apple.com/forums/thread/74371) — Finder .app PATH gotcha
- [ffmpeg-formats docs](https://ffmpeg.org/ffmpeg-formats.html) — concat demuxer, avoid_negative_ts, genpts, movflags
- [ffprobe docs](https://ffmpeg.org/ffprobe.html) — show_packets keyframe extraction
- [GPAC MP4Box wiki](https://github.com/gpac/gpac/wiki/Check-key-frame-alignment-with-MP4Box) — stss atom
- [swift-argument-parser](https://github.com/apple/swift-argument-parser) — CLI framework
- [SPM share-code pattern](https://digitalflapjack.com/blog/spm-share-code-between-targets/) — lib + executable targets
- [SwiftFFmpeg](https://github.com/sunlubo/SwiftFFmpeg) — libav* wrapper caveat
- [WWDC22 session 110379](https://developer.apple.com/videos/play/wwdc2022/110379/) — async thumbnail API
- [openradar 44904505](https://github.com/lionheart/openradar-mirror/issues/20497) — seek-tolerance bug
- [Bitmovin: hvc1 vs hev1](https://community.bitmovin.com/t/whats-the-difference-between-hvc1-and-hev1-hevc-codec-tags-for-fmp4/101) — param-set placement, splice tolerance
- [LosslessCut troubleshooting.md](https://github.com/mifi/lossless-cut/blob/master/docs/troubleshooting.md) — keyframe-snap bug #1216, VP9/mkv #2804
