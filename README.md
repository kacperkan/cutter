# Cutter

A macOS-native lossless video cutter — a fast SwiftUI app and a `cutter` CLI that
share one core. Select segments by dragging on a waveform timeline, hear the audio
under your cursor as you scrub, and export cuts **without re-encoding**. Frame-exact
"smart cut" re-encodes only the boundary GOP; everything else is a pure stream copy.

Think [LosslessCut](https://github.com/mifi/lossless-cut), but native to macOS,
with a real audio-scrubbing timeline and a scriptable CLI.

## Highlights

- **Lossless first.** Segments are extracted with `ffmpeg -c copy` (zero quality loss).
  Frame-exact edits re-encode only the single GOP before the next keyframe, then
  stream-copy and concat the rest.
- **Safe on tricky sources.** HDR / Dolby Vision / 10-bit / VFR and undecodable
  splice seams automatically fall back to a keyframe-snap lossless cut with a
  visible warning — never a silent quality drop.
- **Waveform timeline.** LosslessCut-style peak+RMS envelope, per audio channel.
  Zoom with `⌘`+scroll or pinch (up to 64×), pan freely, with an overview minimap
  and time ruler so you always know where you are.
- **Audio scrubbing.** Drag the timeline and hear the audio under your cursor
  (pitch intact), while the video frame follows.
- **Copyable ffmpeg commands.** Every segment gives you a ready-to-paste one-liner
  or the exact multi-command smart-cut script.
- **Portable plans.** Export a JSON manifest of your segments + commands that any
  tool — or Cutter itself — can re-load and apply.
- **CLI + GUI, one core.** Same cutting engine drives both; identical outputs.

## Requirements

- macOS 14+
- [ffmpeg](https://ffmpeg.org) and ffprobe on `PATH` (`brew install ffmpeg`).
  The app also probes the standard Homebrew locations, so a Finder-launched app
  finds them even without a shell `PATH`.

## Install

Build and package (no Xcode project needed — pure SwiftPM):

```sh
./scripts/package.sh
cp -r dist/Cutter.app /Applications/       # standalone app
sudo cp dist/cutter /usr/local/bin/cutter  # terminal CLI
```

Or run from source:

```sh
swift run CutterApp            # launch the GUI
swift run cutter --help        # the CLI
```

## GUI quick start

1. **Open** a video (button, drag-and-drop, or `open -a Cutter file.mp4`).
   The window resizes to fit the video (scaled down if larger than the screen).
2. **⌃-drag** on the timeline to mark a segment. Plain drag scrubs (audio + frame
   follow your cursor); click selects + seeks.
3. **Resize** a segment by dragging its edge; **right-click** for Delete / Copy
   command / Copy exact script / Export this segment.
4. **Space** plays/pauses; with a segment selected it loops just that segment.
   `,` / `.` step one frame. `⌘=` / `⌘−` / `⌘0` zoom in / out / fit.
5. **Export segments** to cut files, or **Export plan** to hand off a JSON manifest.

## CLI

```sh
# Extract two segments, frame-exact, into a folder named after the video
cutter cut input.mp4 --seg 00:01:23.456-00:02:34.567 --seg 5:00-6:10 --smart

# Stream info + keyframes as JSON
cutter probe input.mp4

# Print the ffmpeg command(s) without running them
cutter print input.mp4 --seg 1:23-2:34 --smart
```

- Times accept `SS.mmm`, `MM:SS`, or `HH:MM:SS.mmm`.
- Without `--out-dir`, output lands in `<video dir>/<video name>/` (created for you).
- `--smart` = frame-exact; default is keyframe-snap.

See [docs/USAGE.md](docs/USAGE.md) for the full reference, the plan-file schema,
and how lossless / smart cut work under the hood.

## Raycast

With `Cutter.app` in `/Applications`, Raycast indexes it automatically (search
"Cutter"). The `raycast/` directory has script commands (Open in Cutter, Probe,
Cut Segment) — add it via Raycast → Settings → Extensions → Script Commands →
Add Script Directory.

## How it works

Cutter shells out to ffmpeg/ffprobe rather than linking libav* — it stays small and
the copyable commands are exactly what it runs. AVFoundation handles playback,
waveform, and seeking; all cutting is ffmpeg. See
[CONTEXT.md](CONTEXT.md) for the domain glossary and
[SPEC.md](SPEC.md) for the full specification (goals, invariants, task history,
and the bug/backprop log).

## Development

```sh
swift build          # build app + CLI
./scripts/test.sh    # run the test suite (or plain `swift test`)
```

The core logic (cutting, probing, waveform, plans, playback math) lives in
`CutterCore` and is unit-tested against real ffmpeg-generated fixtures. The app
and CLI are thin shells over it.

## License

MIT — see [LICENSE](LICENSE).
