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
