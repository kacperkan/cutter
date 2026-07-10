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
