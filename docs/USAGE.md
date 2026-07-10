# Cutter — Usage & Reference

## Contents

- [Concepts: lossless vs smart cut](#concepts)
- [GUI reference](#gui)
- [CLI reference](#cli)
- [Plan files (JSON manifests)](#plans)
- [Risky sources & fallback](#risky-sources)
- [Troubleshooting](#troubleshooting)

<a name="concepts"></a>
## Concepts: lossless vs smart cut

A video stream can only be decoded starting from a **keyframe**. Two cut modes
follow from that:

- **Keyframe-snap cut** — pure `ffmpeg -c copy`. Zero re-encoding, so it is
  perfectly lossless, but the start snaps back to the nearest keyframe at or
  before your requested time (it may begin slightly earlier).

- **Smart cut** (frame-exact) — re-encodes only the GOP from your exact start up
  to the next keyframe, stream-copies the rest, and concatenates. The result
  begins exactly where you asked. Only the tiny boundary segment is re-encoded;
  the bulk is untouched.

The GUI always uses smart cut (frame-exact) for Export. The CLI defaults to
keyframe-snap; pass `--smart` for frame-exact.

<a name="gui"></a>
## GUI reference

### Opening

- **Open…** button, drag-and-drop onto the window, `open -a Cutter file.mp4`,
  or Finder "Open With → Cutter". A `.cutter.json` plan opens as a plan.
- The window resizes to fit the video, scaled down to fit the screen for
  high-resolution sources.

### Timeline

| Action | Result |
|---|---|
| Plain drag | Scrub — video frame + audio follow the cursor (video stays paused) |
| `⌃` (Ctrl) + drag | Mark a new segment |
| Click | Select the segment under the cursor and seek there |
| Drag a segment edge | Resize (nearest border wins; clamps, never flips) |
| Right-click a segment | Delete · Copy command · Copy exact script · Export this segment |
| `⌘`+scroll / pinch | Zoom, anchored at the cursor (1×–64×) |
| Two-finger horizontal scroll | Pan the zoomed view |

When zoomed, an **overview minimap** shows the whole file with the visible window
boxed; drag it to pan. A **time ruler** adapts its tick spacing to the zoom level.

### Playback (transport bar, below the video)

| Key / control | Action |
|---|---|
| `Space` | Play/pause. With a segment selected, loops just that segment |
| `,` / `.` | Step one frame back / forward |
| ◀ / ▶ buttons | Frame-step |
| Volume slider | Playback volume |

Loop entry is smart: if the playhead is inside the selected segment, play resumes
from there; otherwise it jumps to the segment start.

### Export

- **Export segments** — cuts the files. Output goes to `<video dir>/<video name>/`
  by default; use **Output…** to choose another directory. Exported files appear
  as clickable links in the footer (open in default player, or reveal in Finder).
- **Export plan** — writes a JSON manifest only (no cutting). See below.
- **Open plan…** — restores a session from a manifest.

<a name="cli"></a>
## CLI reference

### `cutter cut`

```
cutter cut <input> --seg <A-B> [--seg <A-B> …] [--smart] [--out-dir <dir>]
```

Extracts each segment to its own file. `--smart` = frame-exact; otherwise
keyframe-snap. Without `--out-dir`, files land in `<video dir>/<video name>/`
(created if needed). On a risky source the smart cut falls back to keyframe-snap,
prints a warning to stderr, and exits 0.

### `cutter probe`

```
cutter probe <input> [--keyframes <A-B>]
```

Prints stream info (codec, dimensions, pixel format, HDR/DV metadata) and,
optionally, keyframe timestamps in a range, as JSON on stdout.

### `cutter print`

```
cutter print <input> --seg <A-B> [--smart]
```

Emits the ffmpeg command(s) for a cut **without running them** — a single
one-liner for keyframe-snap, or the full multi-command script for `--smart`.

### Time format

`SS`, `SS.mmm`, `MM:SS`, `MM:SS.mmm`, or `HH:MM:SS.mmm`. A segment is `START-END`.

<a name="plans"></a>
## Plan files (JSON manifests)

A plan describes a cutting job without performing it, so another tool — or Cutter
itself — can re-apply it. Schema (version 1):

```json
{
  "version": 1,
  "source": "/absolute/path/to/video.mp4",
  "duration": 128.4,
  "outputDirectory": "/absolute/path/to/video",
  "segments": [
    {
      "start": 3.0,
      "end": 6.0,
      "mode": "smart",
      "output": "video-seg01.mp4",
      "command": "ffmpeg -y -ss 00:00:02.000 -i /abs/video.mp4 -t 00:00:04.000 -map 0 -c copy -ignore_unknown -avoid_negative_ts make_zero /abs/video/video-seg01.mp4"
    }
  ]
}
```

- `start` / `end` are the source of truth — a consumer can apply frame-exact cuts
  from them.
- `command` is a ready-to-run keyframe-snap one-liner for convenience.
- `mode` is `"smart"` or `"snap"`.
- Loading a plan with a higher `version` than the build supports fails cleanly
  (it does not crash).

<a name="risky-sources"></a>
## Risky sources & fallback

Smart-cut re-encoding is unsafe on some sources, so Cutter detects them via
ffprobe and falls back to a keyframe-snap lossless cut with a visible warning:

- **HDR** — `color_transfer` of `smpte2084` (PQ) or `arib-std-b67` (HLG), or
  `bt2020` primaries.
- **Dolby Vision** — a `DOVI configuration record` side-data entry.
- **>8-bit** — 10/12-bit pixel formats.
- **Variable frame rate** — confirmed by both a rate-field mismatch and
  packet-duration variance.
- **Open-GOP HEVC** — if the re-encoded splice seam fails a decode check, Cutter
  discards it and falls back rather than shipping a corrupt file.

Audio note: a tiny click can occur at a smart-cut seam due to AAC encoder priming.
This is an inherent ffmpeg/AAC limitation, surfaced as a warning.

<a name="troubleshooting"></a>
## Troubleshooting

- **"ffmpeg/ffprobe not found"** — `brew install ffmpeg`. Cutter probes `PATH`
  plus `/opt/homebrew/bin` and `/usr/local/bin`.
- **App won't open on another Mac** — the build is ad-hoc signed, not notarized.
  Right-click → Open once, or notarize with an Apple Developer ID.
- **No waveform** — the file may have no audio track (a note appears in the
  footer), or ffmpeg couldn't decode its audio.
