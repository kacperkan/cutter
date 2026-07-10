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
