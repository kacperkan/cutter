# Findings Board: macOS-native lossless video cutter (GUI + CLI, ffmpeg smart cut, keyframe timeline)

> Shared coordination state for research agents.
> Later agents read this before searching to avoid duplicates and build on earlier work.

(No findings yet — agents will populate this.)
## Agent: library-landscape

### Q1: Tool/library landscape for lossless mp4/mov cutting on macOS

- Found: ffmpeg `-c copy` (stream copy) does zero-quality-loss cutting but snaps cut points to the nearest keyframe/I-frame; typical GOP is 48–150 frames (2–5s at 30fps) [source: https://32blog.com/en/ffmpeg/ffmpeg-lossless-cut-fast]
- Found: `-c copy` A/V can drift at non-keyframe cut points; `-avoid_negative_ts make_zero` is standard mitigation [source: https://www.mux.com/articles/clip-sections-of-a-video-with-ffmpeg]
- Found: AVAssetExportPresetPassthrough: for arbitrary (non-keyframe) timeRange, AVFoundation inserts an **edit list** to mask frames from keyframe to requested start — "most MP4 demuxers don't properly handle edit lists", so output looks right in QuickTime/AVPlayer but wrong in ffmpeg/VLC [source: https://developer.apple.com/forums/thread/50358]. Load-bearing gotcha.
- Found: GPAC/MP4Box splits also snap start to previous random-access point; `MP4Box -std -diso | grep SyncSampleEntry` exposes stss keyframe data [source: https://github.com/gpac/gpac/wiki/Check-key-frame-alignment-with-MP4Box]
- Found: Smart Cut (LosslessCut) = copy all except boundary GOP(s), re-encode only those, concat [source: https://github.com/mifi/lossless-cut/issues/126, discussions/2281]
- Found: LosslessCut Smart Cut failure modes: reliable only on "some" h264, "only a few" h265; scans up to 60s forward for keyframe (errors if none); bitrate auto-detect w/ size/duration fallback; stitch-point glitches; multi-video-stream unsupported; subtitle sync breaks [source: https://github.com/mifi/lossless-cut/issues/126]
- Found: No head-to-head benchmark ffmpeg vs AVAssetExportSession vs MP4Box exists.
- Confidence: HIGH mechanics per-tool; MEDIUM on "most reliable" (no comparative benchmark). Edit-list issue = citable reason to prefer ffmpeg `-c copy` + Smart Cut over AVAssetExportSession passthrough.

### Q2: Fastest keyframe/sync-sample index extraction from multi-GB mp4/mov

- Found: `-skip_frame nokey` still (partially) decodes; faster than full decode but not metadata-only [source: https://gist.github.com/ShannonScott/59a7995777e496e7a933935bab8f1691]
- Found: `ffprobe -show_packets -show_entries packet=pts_time,flags` = demux-only, no decode; `flags` contains `K` for keyframes; structurally faster than any -show_frames approach [source: https://ffmpeg.org/ffprobe.html]
- Found: No measured perf numbers anywhere comparing -show_packets vs -skip_frame nokey vs stss atom read vs AVFoundation. Searched, not found.
- Found: Reading `stss` (Sync Sample) atom directly = conceptually fastest, pure box/atom metadata parse, no demux pass; MOV uses same stss structure [source: https://github.com/gpac/gpac/wiki/Check-key-frame-alignment-with-MP4Box]
- Found: AVSampleCursor is the AVFoundation surface for stepping sync samples w/o decode; iOS availability questioned in forum, macOS availability unconfirmed in sources found [source: https://developer.apple.com/forums/thread/42751]
- Confidence: LOW-MEDIUM (no measurements). Qualitative ranking HIGH: stss read > packet demux > skip_frame nokey > full decode. Recommend project-side microbenchmark.

### Q3: Swift ecosystem — shared package, CLI, ffmpeg wrappers

- Found: swift-argument-parser 1.8.0 current (Jul 2026); min Swift 6 (1.7.1 last for older toolchains) [source: https://github.com/apple/swift-argument-parser, swiftpackageindex.com]
- Found: Canonical pattern: one SwiftPM package, library target (CutterCore) + `.executableTarget` (cutter CLI); Xcode app depends on same local package [source: https://digitalflapjack.com/blog/spm-share-code-between-targets/]
- Found: Gotcha — cross-target symbols must be `public`; struct memberwise inits not implicitly public [same source]
- Found: Pure SwiftPM macOS app binary = unsigned; real Xcode target needed for signing/notarization [source: https://theswiftdev.com/how-to-build-macos-apps-using-only-the-swift-package-manager/]
- Found: SwiftFFmpeg (sunlubo) = libav* C API wrapper, FFmpeg 7.1+, "API not guaranteed stable"; intrusive-memory/SwiftFFMpeg "not production ready". No maintained wrapper for invoking ffmpeg CLI — plain `Process` is the defensible choice [source: https://github.com/sunlubo/SwiftFFmpeg]
- Confidence: HIGH on argument-parser + package pattern; MEDIUM-LOW wrapper rec (judgment: use Process).

### Q4: Video preview + timeline — thumbnails and seeking

- Found: AVAssetImageGenerator `images(for:)` async AsyncSequence API (WWDC22) takes CMTime arrays; `generateCGImageAsynchronously()` replaces deprecated sync `copyCGImage()` [source: https://developer.apple.com/videos/play/wwdc2022/110379/, https://developer.apple.com/documentation/avfoundation/avassetimagegenerator]
- Found: Set `appliesPreferredTrackTransform = true` (rotation) + `maximumSize` cap for filmstrip thumbs [source: Apple docs]
- Found: `requestedTimeToleranceBefore/After` default non-zero; `.zero` needed for frame-exact thumbs but slower [source: https://medium.com/@ruchiram4/swift-extract-frames-from-video-707ddca05674 — anecdotal perf claim]
- Found: AVPlayer.seek `.zero` tolerances = sample-accurate; `.positiveInfinity` = fast imprecise [source: Apple docs]
- Found: Open radar rdar://44904505 — NON-ZERO tolerance windows not honored (seek to 219s tolBefore=1s can land at 210s); zero-tolerance works as specified [source: https://github.com/lionheart/openradar-mirror/issues/20497]
- Confidence: HIGH API surface; MEDIUM-HIGH tolerance bug (unverified against current macOS).

### Notes
- No perf data for keyframe-index extraction → internal microbenchmark needed.
- AVAssetExportSession passthrough worse failure mode (edit lists) than ffmpeg -c copy → ffmpeg default correct.
## Agent: existing-art

### Q1: LosslessCut smart cut implementation

- Found: Smart cut lives in `src/renderer/src/smartcut.ts` (94 lines — `needsSmartCut()`, `getCodecParams()`) and `src/renderer/src/hooks/useFfmpegOperations.ts` (`cutEncodeSmartPart` ~L481, `cutSegment` in `cutMultiple` ~L589–710) [source: https://github.com/mifi/lossless-cut]
- Found: `needsSmartCut`: reads keyframes via `readKeyframesAroundTime` ±10s window; keyframe at exact time (tol < 0.000001) → no smart cut; else `findNextKeyframe` at/after cut point (retry 60s window); re-encode desiredCutFrom → that keyframe [smartcut.ts L12–46]
- Found: Params matched: **codec** (`codec_name`, remap av1→libsvtav1), **bitrate** (stream bit_rate, fallback size*8/duration, ×1.2 safety), **timebase** (`-video_track_timescale` from getVideoTimebase). Passes `-bf <has_b_frames>` if source had B-frames [smartcut.ts L48–92]
- Found: **profile & level explicitly commented out** — "seems like ffmpeg handles this itself well when encoding same source file". **pix_fmt & colorspace never set** in smart-cut path. (Contradicts DeepWiki AI summaries — trust source.) [smartcut.ts L86–89]
- Found: Re-encode cmd: `-ss <cutFrom> -i <file> -ss 0 -t <dur> -map ... -c:v <codec> -b:v <bitrate> -ignore_unknown -video_track_timescale <n> [-bf <n>] -f <fmt> -y <out>`. `-ss` before `-i` for speed; second `-ss 0` post-input else "output starts with empty black after merging" [useFfmpegOperations.ts ~L480–545]
- Found: Concat: concat demuxer, list via stdin `-f concat -safe 0 -protocol_whitelist file,pipe,fd -i -`; second input for `-map_metadata`; `-ignore_unknown`, movflags, `-video_track_timescale`. Segments: `smartcut-segment-encode-{i}` + `smartcut-segment-copy-{i}` (keyframe-mode losslessCutSingle). Seam: encode end = `Math.max(desiredCutFrom + frameDuration, losslessCutFrom - frameDuration)` — one frameDuration subtracted to avoid dup/zero-len frames [useFfmpegOperations.ts ~L116–230, 685–704]
- Found: Guard: segment entirely between two keyframes (losslessCutFrom > cutTo) → re-encode whole segment, skip concat (PR #1267). Single video stream only [useFfmpegOperations.ts L660–664]
- Found: Bugs: #126 stitch-point glitches, audio accuracy, h264 best/h265 inconsistent; #2525 (closed not-planned) corrupted output on files w/ `mett` metadata streams (Pixel 9a HEVC) — non-AV data streams mishandled; #1834 request: cut audio separately (AAC not keyframe-bound); #964 mp4 ~30ms vs mkv 200–500ms drift after cut+merge; #2356 audible click near segment starts [sources: github issues]
- Found: Troubleshooting doc: "Smart cut is experimental, don't expect too much... duplicate segments → try 'Shift all start times'. Sometimes helps to remux to mp4 first (e.g. from mkv)" [docs/troubleshooting.md L57–61]
- Confidence: HIGH (source read directly, master 2026-07-09; 41,962 stars, last push 2026-06-22)

### Q2: Other smart-cut implementations

- Found: **skeskinen/smartcut** (Python, PyAV — ffmpeg internals not CLI; 275 stars) — README Feb 2026: "no longer being updated", folded into closed-source Smart Media Cutter. Tests cover h264 all profiles (baseline→high444), h265 incl CRA/BLA, VP9, AV1, container conversions — broader than LosslessCut [source: https://github.com/skeskinen/smartcut]
- Found: smartcut version history = bug map for any implementation: v1.6 "proper HEVC CRA and RASL frames" + "hev1 tag for h265 in mp4/mov"; v1.3.1 h265 memory blowup + "CRA to BLA conversion"; v1.3.2 large-GOP memory + certain h264 streams; v1.5 missing-DTS inputs [smartcut README]
- Found: **avcut** (C, 139 stars, unmaintained) — buffers whole GOPs, re-encodes BOTH boundary GOPs; encoder/profile manual via -e/-p flags; "works reliably for some videos, artifacts with others"; tested mkv only [source: https://github.com/anyc/avcut]
- Found: **VidCutter** (1,972 stars) smart cut experimental, multiple open issues (#114, #306, #407) [source: https://github.com/ozmartian/vidcutter]
- Found: Landscape: VideoReDo dead, Avidemux SmartCopy removed in 2.6 (now keyframe-only), Machete/SolveigMM commercial. ffmpeg `-f segment -c copy` = keyframe-boundary only; frame-accurate needs `-force_key_frames` + full re-encode [smartcut README "Other projects"]
- Confidence: HIGH (primary sources)

### Q3: Keyframe extraction / timeline / snap logic in LosslessCut

- Found: `readFrames()`: `ffprobe -v error [-read_intervals <from>%<to>] -show_packets -select_streams <idx> -show_entries packet=pts_time,flags -of json` → filter `flags[0] === 'K'`, sort by pts_time [ffmpeg.ts L76–93]
- Found: **Windowed strategy**: never scans whole file — `-read_intervals` around point of interest; `readKeyframesAroundTime` 10s window, retry 60s; >60s keyframe interval → "Cannot find any keyframe after the desired start cut point" error [ffmpeg.ts L63–68, 102–140]
- Found: Timeline keyframe marks populated lazily on scrub/zoom via same window mechanism ("zoom in to see them") [troubleshooting.md L39]
- Found: `FindKeyframeMode = 'nearest' | 'before' | 'after'`; findNearestKeyframe (minBy abs), findPreviousKeyframe (time <= t), findNextKeyframe (time >= t) [ffmpeg.ts L111–136]
- Found: Keyframe cut mode = `-ss` **before** `-i`; snaps to nearest **previous** keyframe (at or before requested ts). Known ffmpeg bug #1216: some files cut from keyframe before the intended one — workaround nudge cutpoint few frames forward [troubleshooting.md L17–27]
- Found: `-accurate_seek` (default since ffmpeg 2.1) doesn't change keyframe-snap constraint under stream copy [source: https://www.ffmpeg-micro.com/blog/ffmpeg-ss-t-to-seeking]
- Found: More bugs: VP9+mkv output ignores start keyframes (#2804, workaround mp4 out); too-few-keyframes files may fail to cut (#2864) [troubleshooting.md]
- Confidence: HIGH (primary source + maintainer docs)

### Q4: macOS-native Swift lossless cutters

- Found: No maintained open-source Swift-native lossless cutter found. Closest: Apple AVKit sample "Implementing Trimming in a macOS Player", AVFoundation trim gists, pikachu987/VideoTrim (UI widget) [sources: developer.apple.com/documentation/avkit, gists]
- Found: AVAssetExportPresetPassthrough "exports asset in current format", ignores AVVideoComposition; same keyframe constraint as -c copy; no native smart-cut equivalent — would need hand-built AVAssetReader/Writer GOP-splice. Every surveyed tool (LosslessCut, VidCutter, smartcut, avcut) wraps ffmpeg/PyAV instead of platform APIs [source: Apple docs + survey]
- Found: NextLevel/NextLevelSessionExporter = general transcoder, no GOP-boundary logic [source: github]
- Confidence: LOW-MEDIUM (no direct precedent exists — itself informative)

### Contradictions
1. DeepWiki claims LosslessCut matches profile/level/pix_fmt/colorspace — FALSE per source read; profile/level commented out, pix_fmt/colorspace absent.
2. smartcut (Python) looks active in cached search results — actually "no longer updated" per Feb 2026 README banner.
3. Keyframe-snap direction: verified "at or before" (previous), not vague "nearest".
## Agent: best-practices+pitfalls

### Q1: concat demuxer pitfalls for smart-cut seam (re-encoded head + copied tail)

- Found: `-avoid_negative_ts` values: auto (default), disabled, make_non_negative (shifts only leading negatives, preserves relative sync), make_zero (first ts = 0) [source: https://ffmpeg.org/ffmpeg-formats.html]
- Found: ffmpeg guidance for concat workflow: cut with `-c copy` needs `-avoid_negative_ts 1` (make_non_negative) if segment will be used with concat demuxer [source: https://github.com/mifi/lossless-cut/discussions/1874, ffmpeg docs]
- Conflict: generic trim tutorials recommend make_zero; for concat-destined segments make_non_negative is documented-correct (make_zero can re-anchor per-segment, reintroducing discontinuities at join). MEDIUM — trac wiki inaccessible (cert expired fftrac-bg, Anubis block trac.ffmpeg.org), relied on cached extraction.
- Found: concat demuxer: "first file starts at 0, each next starts where previous finishes... globally, may cause gaps if streams not exactly same length"; inaccurate durations cause artifacts — override with explicit `duration` directive in list file [source: ffmpeg-formats.html]
- Found: `-fflags +genpts` regenerates missing PTS from DTS — fixes "DTS out of order/non-monotonic" at re-encode→copy seam [source: ffmpeg-formats.html, renderio.dev/blogs/ffmpeg-concat-guide/]
- Found: AAC priming = real seam hazard: native AAC enc ~1024 samples delay; QuickTime/CoreAudio historical 2112; ffmpeg adds mute pre/suffix on transcode; "causes problems when concatenating transcoded audio". mp4 `elst` gapless signaling NOT reliably honored — "QuickTime always falls back on historical 2112 method" [source: https://developer.apple.com/forums/thread/81268, https://bugzilla.mozilla.org/show_bug.cgi?id=1321249]
- Found: `-movflags negative_cts_offsets` (CTTS v1) reduces need for edit lists with B-frames; `ignore_editlist`/`advanced_editlist` demuxer opts relevant for verifying output carries no masking elst [source: ffmpeg-formats.html]
- Found: dominant real-world seam failure = mismatched params between segments (sample rate, profile, resolution, fps) or VFR sources [source: renderio.dev]
- Found: `-movflags +faststart` = playback-start hygiene, orthogonal to seam correctness
- Recipe (synthesis, MEDIUM): head re-encode + tail copy both with `-avoid_negative_ts make_non_negative`; concat pass `-fflags +genpts` defensively + `-movflags +faststart`. AAC priming problem NOT solvable by flags alone — accept as known limitation (matches LosslessCut #1834, #2356).
- Confidence: HIGH demuxer mechanics; MEDIUM flag choice for concat; AAC seam = unsolved area.

### Q2: ffprobe detection recipes (HDR/DV, 10-bit, VFR)

- Found: DV: `side_data_list` entry `"side_data_type": "DOVI configuration record"` w/ dv_profile, dv_level, rpu_present_flag, bl_present_flag, el_present_flag, dv_bl_signal_compatibility_id. Cmd: `ffprobe -v quiet -show_entries stream:side_data -print_format json` [source: ffmpeg-user 2024-June/058320, Tdarr#992]
- Found: DV profile 5 = DV-only (IPTPQc2, no HDR10 base) = highest risk, no fallback; profile 8.1 = HDR10-compatible base layer, degrades gracefully. Risk-tier by dv_profile, not mere DV presence [source: professionalsupport.dolby.com, jellywatch.app 2026]
- Found: HDR: `color_transfer` smpte2084 (PQ) | arib-std-b67 (HLG); `color_primaries` bt2020. Cmd: `ffprobe -show_entries stream=color_transfer,color_primaries,color_space` [source: codecalamity.com, probe.dev]
- Found: 10-bit: `pix_fmt` name (yuv420p10le) + `bits_per_raw_sample` (may be 0/unset — check both). Cmd: `ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt,bits_per_raw_sample -of default=nw=1` [source: videohelp forum]
- Found: VFR cheap gate: `r_frame_rate` vs `avg_frame_rate` mismatch. False positive: 23.976fps vs 1/90000 timebase can look VFR [source: videohelp 397307, gist yohhoy]
- Found: VFR authoritative: `vfrdet` filter (ffmpeg 4.0+): `ffmpeg -i in -vf vfrdet -f null -` → `VFR:0.400005 (15185/22777)...`; 0 = CFR. Full decode cost [source: ffmpeg doxygen vf_vfrdet, stoyanovgeorge wiki]
- Found: middle tier: packet `pts_time`/`duration_time` variance via -show_packets (metadata-only) [source: renderio.dev]
- Recommended tiering (synthesis): rate-field mismatch gate → packet variance → vfrdet opt-in deep check.
- Confidence: HIGH fields/commands; MEDIUM tiering ranking.

### Q3: boundary-GOP re-encode settings for clean seam (h264/h265)

- Found: smartcut changelog: v1.7 "set hev1 encoder tag for h265 in mp4/mov — improves compatibility"; v1.6 HEVC CRA+RASL handling; v1.3.1 CRA→BLA conversion; v1.5 missing-DTS; v2.4.6 (2026-05-12) fixed h264 level chosen too high w/ veryslow — implies smartcut DOES compute level explicitly (contra LosslessCut's punt) [source: smartcut README]
- Found: hvc1 = out-of-band param sets (SPS/PPS/VPS once in sample description; Apple/QuickTime/Safari require); hev1 = in-band (repeated, splice-tolerant). Explains smartcut's hev1 choice for concat output — in-band forgiving when splicing re-encoded GOP w/ different SPS/PPS against copied tail [source: community.bitmovin.com hvc1-vs-hev1]
- Found: CRA/BLA/RASL mechanism: RASL leading pictures reference pre-RAP frames, must be DROPPED when CRA used as splice start; bare CRA at splice = corruption risk; CRA→BLA conversion explicitly signals broken link. Core reason h265 smart cut fragile vs h264 (IDR-only) [source: HEVC spec concepts corroborated by smartcut changelog]
- Found: NO source documents definitive "must-match param checklist" for seam. Evidence gap — empirical testing needed. smartcut's h265 edge = frame-type handling + hev1 tag, not documented param discipline.
- Confidence: MEDIUM-HIGH mechanism; LOW checklist (gap).

### Q4: `-ss` before `-i` with `-c copy`

- Found: `-ss` before `-i`: frame-accurate under TRANSCODE (since ffmpeg 2.1, decode-and-discard from keyframe; `-noaccurate_seek` reverts); under `-c copy` still snaps to nearest PRECEDING keyframe (at-or-before, never after) [source: trac wiki /wiki/Seeking via cache — VERIFY manually, fetch blocked]
- Found: `-ss` before `-i` resets output timestamps to 0; `-t`/`-to` relative to seek point; `-copyts` preserves absolute timeline (don't use unless needed)
- Found: `-i` before `-ss` + `-c copy` failure: "no video for a few initial seconds" black output [source: lossless-cut PR #13]
- Found: A/V keyframe misalignment → audio starts earlier/later than video, negative ts on one stream; make_zero standard for standalone, make_non_negative for concat-destined
- Recipe: standalone: `ffmpeg -ss <start> -i in.mp4 -t <dur> -c copy -avoid_negative_ts make_zero out.mp4`; concat-destined: make_non_negative
- Confidence: HIGH semantics; MEDIUM trac wording (cache-derived).

### Q5: Homebrew ffmpeg discovery + Swift Process pitfalls

- Found: Apple Silicon → /opt/homebrew/bin/ffmpeg; Intel → /usr/local/bin/ffmpeg (fixed Homebrew convention) [source: cloudinary.com + Homebrew docs]
- Found: Finder-launched .app gets launchd minimal env, NOT shell PATH (.zshrc/.zprofile not sourced) [source: https://developer.apple.com/forums/thread/74371]
- Found: mitigations: probe hardcoded paths w/ FileManager (recommended); or `/bin/zsh -l -c "which ffmpeg"` once at launch; or trampoline pattern [source: Apple forums + standard practice]
- Found: Swift `Process` inherits launching app's env — for GUI app = launchd env, not shell
- Confidence: HIGH paths + PATH gotcha; MEDIUM mitigation recipe.

### Cross-cutting
- trac.ffmpeg.org blocked (Anubis), fftrac-bg cert expired — Seeking/Concatenate wiki findings cache-derived, MEDIUM. Human should verify in browser.
- AAC priming/gapless at seam = genuinely unsolved ecosystem-wide. Spec should treat audio-seam clicks as accepted known limitation.
- DV risk-tiering needs dv_profile granularity (5 > 8.1 risk), not binary DV detection.
