# SPEC

## §G GOAL
macOS-native GUI + CLI lossless video cutter: open mp4/mov, drag N segments on keyframe-aware timeline, live copyable ffmpeg cmd per segment; in-app export = frame-exact smart cut; `cutter` CLI same cuts headless.

## §C CONSTRAINTS
- lossless first: stream-copy everything except smart-cut boundary GOP
- risky src (HDR/DV | 10-bit | VFR) → smart cut refused → keyframe-snap fallback + visible warn. ⊥ silent degrade. export ⊥ fail on risky src.
- copy menu = 2 artifacts: quick one-liner (keyframe-snap `-c copy`) | exact smart-cut script (multi-cmd + concat)
- stack: Swift + SwiftUI, macOS 14+, AVFoundation/AVKit preview
- cuts via subprocess ffmpeg/ffprobe: PATH + brew paths probed; absent → friendly err + `brew install ffmpeg` hint
- GUI & CLI share one core → identical outputs
- cut-mode defaults: GUI = smart cut always (no toggle, keyframe marks hidden — engine still keyframe-aware); CLI = keyframe-snap, `--smart` opt-in
- out-of-scope v1: segment merge, track select, rotation/metadata edit, batch queue, containers ∉ {mp4,mov}, codecs ∉ {h264,h265} (+aac passthrough)
- smart-cut re-encode: match codec + bitrate(×1.2) + timebase + `-bf`; compute level explicitly; h265 → `hev1` tag; pix_fmt/colorspace matching validated empirically via test corpus (§R.2, §R.4)
- keyframe index: windowed `ffprobe -show_packets -read_intervals` 10s→60s retry, ⊥ full-file scan; stss-atom read microbenched during T3 (§R.5)
- AAC seam clicks @ smart-cut boundary = accepted known limitation (⊥ fixable by flags), ! surfaced in UI/CLI warning (§R.7)
- waveform: ~20k buckets extracted once (full-file PCM decode already single-pass); renderer downsamples visible slice to ~2× pixel width; ⊥ per-window re-extraction
- ? distribution: unsigned personal build | notarized → affects CLI install path

## §I INTERFACES
- app: open mp4/mov → timeline w/ audio waveform → drag segments → per-segment copyable ffmpeg cmd → Export runs smart cut
- app timeline: ⌘+scroll|pinch = zoom @ cursor anchor (1–64×), h-scroll = free pan (detaches playhead-follow; playback re-attaches); ⌘= ⌘− ⌘0 shortcuts
- app segments: borders always grabbable (±5px, resize cursor); border drag = resize + scrub-follow; click = select + seek; drag elsewhere = new segment; right-click menu: Delete | Copy command | Copy exact script | Export this segment
- app transport bar (below video, always visible, ⊥ on-video overlay): play/pause, current/duration, frame-step ◀/▶, volume; raw video via custom AVPlayerLayer view (AVKit overlay disabled)
- app shortcuts (window-level NSEvent monitor): space = play/pause (segment selected → loop that seg, else whole video); `,`/`.` = frame-step ∓1/fps
- app window: resizable (WindowGroup); video pane expands to fill extra height
- app timeline drag: plain drag = scrub only (seek + audio, ⊥ segment); ⌃+drag = mark segment; border drag = resize; click = select+seek
- app audio scrub: pointer motion → dedicated AVPlayer plays @ natural rate 1 (pitch intact) from cursor, seek-follows, pauses after 120ms idle (motion-gated); video stays paused
- cmd: `cutter cut <in> --seg <A-B> [--seg …] [--smart] [--out-dir D]` → segment files
- cmd: `cutter probe <in>` → keyframes + stream info JSON stdout
- cmd: `cutter print <in> --seg <A-B> [--smart]` → emit ffmpeg cmd(s), no run
- app output dir: default = `<video dir>/<video stem>/` (created on demand @ export); "Choose…" overrides per session
- app plan: "Export plan (JSON)" → portable manifest (source abs path, duration, out dir, segments[{start,end,mode,output,command}]), ⊥ cut; "Open plan…" → load manifest, open source (err if missing), restore segments; schema in CutterCore, versioned/Codable
- CLI risky-src fallback: warn stderr, exit 0

## §R RESEARCH
full brief: `context/refs/research-brief-lossless-cutter.md`
id|topic|finding|src
R1|cut engine|ffmpeg CLI via `Process`; ⊥ AVAssetExportPresetPassthrough — arbitrary start → elst edit list, wrong in ffmpeg/VLC (OK only in QuickTime)|developer.apple.com/forums/thread/50358
R2|smart-cut params|LosslessCut matches only codec (av1→libsvtav1) + bitrate (×1.2, fallback size*8/dur) + timebase + `-bf`; profile/level commented out, pix_fmt/colorspace ⊥ set. smartcut computes level explicitly (v2.4.6 fix) — do same|github.com/mifi/lossless-cut smartcut.ts; github.com/skeskinen/smartcut
R3|seam arithmetic|exact-keyframe (tol<1e-6) → plain copy; encode end = max(cutFrom+frameDur, keyframe−frameDur); seg fully between 2 keyframes → re-encode whole seg, skip concat; single video stream only|lossless-cut useFfmpegOperations.ts
R4|h265 fragility|CRA/BLA/RASL: RASL refs pre-RAP frames → must drop @ splice; CRA→BLA conversion; ! `hev1` tag (in-band SPS/PPS, splice-tolerant) not `hvc1`|smartcut changelog; community.bitmovin.com hvc1-vs-hev1
R5|keyframe index|`ffprobe -show_packets -show_entries packet=pts_time,flags` demux-only (flag `K`); windowed `-read_intervals` 10s→60s retry (LosslessCut, ⊥ full-file scan); stss atom read fastest in theory, unbenchmarked → microbench T3|ffprobe.org docs; GPAC wiki
R6|copy recipe|`-ss` before `-i` + `-c copy` → snap keyframe at-or-before; standalone: `-avoid_negative_ts make_zero`; concat-destined: `make_non_negative`; concat pass: `-fflags +genpts` + `-movflags +faststart`|ffmpeg.org/ffmpeg-formats.html; lossless-cut #1874 (trac cache — verify browser)
R7|AAC seam|priming (1024/2112 samples) → clicks @ transcode seam; elst gapless ignored by QuickTime; ⊥ fixable by flags → accepted limitation|developer.apple.com/forums/thread/81268; mozilla bug 1321249
R8|risky detect|HDR: color_transfer ∈ {smpte2084, arib-std-b67} or primaries bt2020; DV: side_data "DOVI configuration record", tier by dv_profile (5 = no fallback, 8.1 = graceful); 10-bit: pix_fmt name + bits_per_raw_sample (may be 0 — check both); VFR: r_frame_rate ≠ avg_frame_rate gate (23.976 false pos) → packet duration variance → `vfrdet` opt-in|ffmpeg-user 2024-June; dolby.com profiles
R9|ffmpeg discovery|Finder .app = launchd env, ⊥ shell PATH → probe /opt/homebrew/bin (AS) + /usr/local/bin (Intel) via FileManager; fallback `/bin/zsh -l -c "which ffmpeg"`|developer.apple.com/forums/thread/74371
R10|swift pkg|SwiftPM: CutterCore lib + executableTarget; swift-argument-parser 1.8.0 (Swift 6); cross-target symbols ! public (memberwise inits ⊥ implicit); notarization needs Xcode app target|github.com/apple/swift-argument-parser; digitalflapjack.com
R11|misc bugs|ffmpeg #1216: snaps keyframe before intended → nudge fwd few frames; non-AV data streams (`mett`) break concat → `-ignore_unknown`; AVPlayer seek non-zero tolerance buggy (rdar 44904505) → `.zero` only|lossless-cut troubleshooting.md; openradar 20497

## §V INVARIANTS
V1: copy path → ffprobe streams identical in/out (codec, profile, pix_fmt)
V2: smart cut → out starts @ exact selected frame; only boundary GOP re-encoded, rest stream-copy
V3: keyframe-snap → out starts @ keyframe ≤ selection start
V4: risky src (bit depth >8 | transfer PQ/HLG | DV side data | VFR) → smart cut ⊥; fallback keyframe-snap + warn (GUI visible, CLI stderr exit 0)
V5: copied one-liner = valid runnable ffmpeg, reproduces keyframe-snap cut
V6: copied smart script reproduces in-app smart-cut output
V7: ∀ export → out ! AVAsset.isPlayable & `ffmpeg -v error -i out -f null -` → zero decode errors
V8: same input+segments+mode → GUI output ≡ CLI output
V9: concat-destined segment cuts ! `-avoid_negative_ts auto`; standalone cuts ! `make_zero` (empirical ffmpeg 8.1 — B1 overrides §R.6 cache-derived `make_non_negative`)
V10: h265 splice intermediates ! `hev1` (in-band params); final output ! `hvc1` (AVFoundation refuses hev1 — B2); ∀ splice → seam decode-verified (stderr-clean ffmpeg window), errors → snap fallback + warn (§R.4, B2)
V11: ∀ output → elst ⊥ mask media (start-trim beyond B-frame delay); mux ! `-movflags negative_cts_offsets` where codec permits (§R.1, §R.6)
V12: ffmpeg invocations ! `-ignore_unknown`; non-AV data streams ⊥ break concat (§R.11)
V13: smart cut → |audio_start − video_start| ≤ 1 audio frame & out duration = expected −1…+2 video frames (start frame-exact per V2; end overshoot = stream-copy packet granularity, B1) (§R.7)
V14: ∀ seg: 0 ≤ A < B ≤ duration; violation → ⊥ ffmpeg spawn; CLI exit ≠ 0, GUI inline err
V15: VFR verdict = rate-field mismatch AND packet-duration variance confirm (metadata-only); `vfrdet` ⊥ v1 (§R.8)
V16: GUI → subprocess (ffmpeg/ffprobe) ⊥ main thread & ⊥ view body — `waitUntilExit` spins run loop → re-entrant layout abort (B4)
V17: ∀ spawned subprocess → stdin = /dev/null; tty inheritance → ffmpeg SIGTTIN suspend → pipe read hangs forever (B5)
V18: segment resize → clamp [0, duration] & ≥ 0.05s from opposite border, ⊥ border flip; on release snapped-start + copyable cmd recompute
V19: audio scrub → natural rate 1 (pitch intact); sound ⊥ when pointer still ≥120ms; visible player paused ∀ drag; audio player waits item.readyToPlay before rate/seek (else dropped → silence, B9)
V21: loop playback → seg selected + space → play bounded [seg.start, seg.end], @ seg.end → seek seg.start (boundary observer); entry: playhead ∈ seg → resume, ∉ → seek start; ⊥ selection → whole video
V22: frame-step → seek ∓ 1/fps, `.zero` tolerance, pauses; needs fps from §I probe
V23: output dir default = `<video dir>/<stem>/`; created (withIntermediateDirectories) @ export if absent
V24: plan round-trips → save then load restores same source + segment [start,end) set (Codable, version-tagged; unknown version → err ⊥ crash)
V20: AVAudioSourceNode render block ⊥ actor-isolated (built via nonisolated static) — CoreAudio calls it on realtime IO thread, main-actor block → fatal isolation assert (B7)

## §T TASKS
id|status|task|cites
T1|x|scaffold: Swift package, app target + `cutter` CLI target, shared core|-
T2|x|ffmpeg/ffprobe discovery (PATH + brew) + friendly err|§C
T3|x|probe: streams + keyframe index via ffprobe → model|V1
T4|x|keyframe-snap cut engine (`-ss … -to … -c copy`)|V1,V3,V14
T5|x|cmd generator: one-liner + smart script text|V5,V6
T6|x|CLI: cut / probe / print subcommands|I,V8,V14
T7|x|risky-src detector + fallback path|V4,V15
T8|x|smart-cut engine: boundary GOP re-encode + concat per §R.2–R.4, R.6|V2,V9,V10,V12,V13
T9|x|GUI: AVKit player + timeline + keyframe marks + drag segments|I
T10|x|GUI: copy menu, export, warnings (incl AAC-seam note)|V4,V5,V6
T11|x|golden tests: codec corpus (h264 profiles, h265, VFR, 10-bit) + ffprobe assertions|V1,V2,V3,V4,V7,V8,V9,V10,V11,V13,V14
T12|x|timeline audio waveform (ffmpeg PCM peaks, off-main)|I,V16
T13|x|headless GUI verify: ProjectModel in CutterCore (model tests) + `--render-timeline`/`--snapshot` PNG hooks (Bash-launched apps never fire onAppear → GUI paths invisible to smoke tests)|V7,V16
T14|x|automated visual tests: snapshot PNG pixel asserts (waveform teal ratio) in suite + build stamp in window title (stale-instance detector)|V7
T15|x|live scrub (video follows marking, chase-throttled .zero seeks) + waveform zoom (pinch + buttons, 1–64×, playhead-centered window, bucket slicing)|I,V16
T16|x|zoom/pan rework: ⌘+scroll & pinch @ cursor anchor, h-scroll free pan (NSViewRepresentable wheel catcher), ⌘= ⌘− ⌘0, playhead-follow on playback only; 20k buckets + pixel-density downsample|I,§C
T17|x|segment editing: always-live borders (resize + scrub-follow, nearest-wins), click = select+seek, right-click menu (Delete/Copy cmd/Copy script/Export one), ProjectModel.updateSegment|I,V14,V16,V18
T18|x|GUI simplify: smart cut always (toggle removed), keyframe marks + snap hints + diag label removed; waveform status → footer; AppKit cursor rects for borders|I,§C
T19|x|scrub audio v2: main player stays paused (frame-steps via chase seeks); hidden second AVPlayer supplies audio only while pointer slides (>0.01s from origin — clicks silent); border grabs keep offset (⊥ teleport)|I,V16
T20|x|orientation @ zoom: overview minimap (full-file wave + window box + drag-to-pan), adaptive time ruler, playhead readout, off-screen playhead edge arrows; NSViewRepresentable hidden from ImageRenderer snapshots (⊘ placeholder)|I
T21|x|audio scrub rework: AudioScrubber (AVAudioEngine + AVAudioPlayerNode) over hi-fi PCM buffer decoded once on open (off-main); motion-gated 120ms idle, pitch-locked rate 1.0, cursor-glued ~50ms window; replaces hidden-AVPlayer seek approach|I,V19
T22|x|transport bar (custom AVPlayerLayer view, no AVKit overlay): play/pause + time + frame-step + volume; window-level key monitor (space=play/pause|loop, `,`/`.`=frame-step); segment loop w/ boundary observer; video pane fills height|I,V21,V22
T23|x|open exported segments (footer links → NSWorkspace open + reveal in Finder); fit window to video on load (WindowFit: scale down oversize to screen, ⊥ upscale, min-width floor)|I
T24|x|output dir: default `<video dir>/<stem>/` (create @ export), "Choose…" override; thread through export/exportSegment/oneLiner output naming; CLI creates default dir too|I,V23
T25|x|plan manifest: CutterPlan Codable in CutterCore (version, source, duration, outDir, segments); GUI Export plan (JSON, no cut) + Open plan (restore); round-trip test|I,V24
T26|x|packaging: scripts/package.sh → release build, hand-assembled Cutter.app (Info.plist, doc types, ad-hoc sign) + staged `cutter` CLI; no Xcode. Verified: bundle launches, CLI --help works|-
T27|x|file-open routing (`.onOpenURL`: json→plan, else→video) so Finder/`open -a`/Raycast open files; Raycast script commands (open-in-cutter, probe, cut). Verified `open -a Cutter <file>` loads|I

## §B BUGS
id|date|cause|fix
B1|2026-07-09|smart-cut seam +0.15s bloat: `make_non_negative` (§R.6 advice, cache-derived) globally shifted part starts (+0.083s B-frame delay) & concat accumulated; end also +1-2 frames from stream-copy packet granularity|V9 (auto), V13 (−1…+2 frame tolerance)
B2|2026-07-09|hevc smart out unplayable in AVFoundation (`hev1` tag refused) & open-GOP CRA seam → "Could not find ref with POC" RPS decode errors, exactly §R.4 fragility; ffmpeg exit 0 despite errors → naive decode check passed|V10 (hvc1 final + seam verify + fallback)
B3|2026-07-09|GUI abort on file open: "failed to demangle superclass of VideoPlayerView ('So12AVPlayerViewC')" — SwiftPM autolink missed AVKit; 3s launch smoke never instantiated VideoPlayer|Package.swift explicit `.linkedFramework(AVKit/AVFoundation)`; smoke = `CutterApp <file>` 6s alive
B4|2026-07-09|GUI abort on segment add: `oneLiner(for:)` ran ffprobe synchronously inside view body; `waitUntilExit` spun run loop mid-layout → CFRunLoop observer crash|V16; one-liner cached on UISegment, all probe/script work Task.detached
B5|2026-07-10|live waveform "extracting…" forever: ffmpeg child inherited tty stdin from `swift run`-launched app, interactive stdin read from background pgrp → SIGTTIN → state T (suspended) → parent read() never EOFs. Only ffmpeg affected (ffprobe ⊥ read stdin); headless test shells have no tty → unreproducible in suite. Diagnosed via `sample` of live process + `ps` T state|V17 (stdin = nullDevice in ProcessRunner)
B6|2026-07-10|audio scrub super noisy: schedule-tiny-buffers model clicks by nature — each ~50ms slice boundary = discontinuity; `.interrupts` "fix" made it worse (chops playing buffer mid-sample ×60/s). Fades insufficient|rewrote as continuous AVAudioSourceNode: read head chases cursor @ rate 1, gapless stream, per-sample gain ramp; caught-up = auto-silent (motion-gate free); fast-drag snaps read head (glued). AudioScrubWindow removed (orphaned)
B7|2026-07-10|crash on IOThread: `_swift_task_checkIsolatedSwift` fail — AVAudioSourceNode render closure built inside @MainActor method inherited main-actor isolation; CoreAudio invokes it on realtime audio thread → isolation assert abort|V20 (build node via nonisolated static makeSourceNode; window/ramp consts nonisolated)
B8|2026-07-10|manual AVAudioSourceNode scrub still noisy: read head stalls @ cursor between ~60Hz motion events → silence gaps = amplitude modulation buzz; rate-1 can't slow w/o pitch shift|abandoned source-node; V20 obsolete (no render block). NOTE: audio quality unverifiable headless — needs user ear
B9|2026-07-10|`.timeDomain` velocity-rate scrub = no sound at all: rate/seek set before AVPlayerItem readyToPlay (dropped); constant reseek + waitsToMinimizeStalling=false never rendered|simplest audible path: AVPlayer rate 1 seek-follow, await item.readyToPlay in load(). timeDomain/velocity abandoned
B10|2026-07-10|scrub audio echo/doubling: slow drag → rate-1 player outruns cursor → drift>threshold → seek BACKWARD to cursor → replays just-heard audio = echo|seek forward only (when player behind on fast drag); never backward-correct
