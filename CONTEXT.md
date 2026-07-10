# Cutter

macOS-native lossless video cutter: a SwiftUI GUI and a `cutter` CLI sharing one core, extracting segments from mp4/mov via ffmpeg without re-encoding.

## Language

### Cutting

**Segment**:
A user-selected half-open time range [start, end) of the source video, destined to be extracted as its own file.
_Avoid_: clip, region, selection

**Keyframe-snap cut**:
A pure stream-copy cut whose start snaps back to the nearest keyframe at or before the requested start. Zero re-encoding, start may shift earlier.
_Avoid_: lossless cut (all cuts here are lossless-first), rough cut

**Smart cut**:
A frame-exact cut that re-encodes only the GOP between the requested start and the next keyframe, stream-copies the rest, and concatenates. Falls back to a keyframe-snap cut on risky sources or a failed seam.
_Avoid_: precise cut, frame cut

**Risky source**:
A video whose properties (HDR/Dolby Vision, >8-bit, VFR, undecodable splice seam) make smart-cut re-encoding unsafe; always falls back to keyframe-snap with a visible warning.

**Seam**:
The junction inside a smart-cut output where the re-encoded head meets the stream-copied tail.

### Timeline

**Playhead**:
The red marker showing the video's current playback position on the timeline.

**Marking**:
The act of dragging on the timeline to create a segment; the video scrubs along with the drag edge.

**Scrub**:
Seeking the video frame continuously while the pointer moves, paused, without playback. The visible player never free-runs during a drag.

**Transport bar**:
The always-visible row of playback controls below the video (play/pause, current/duration, frame-step, volume). Distinct from AVKit's on-video overlay, which is disabled — the controls never sit on the video.
_Avoid_: controls overlay, HUD

**Loop playback**:
Space with a selected segment plays only that segment, repeating start↔end. Entry is smart: inside the segment → resume from the playhead; outside → jump to the segment start. Space with no selection plays the whole video.

**Output directory**:
Where cut segment files are written. Defaults to a folder beside the source named after the video (no extension), created on demand; overridable per session.

**Plan**:
A portable JSON manifest describing a cutting job without performing it: the source video, its duration, and each segment as `{start, end, mode, output, command}`. Exporting a plan writes only this file (no cutting); another tool — or Cutter itself — loads it to re-apply the same cuts. Distinct from exporting segments, which produces the actual cut files.
_Avoid_: project file, session, recipe

**Frame step**:
Nudging the playhead one frame (±1/fps) via the transport buttons or the `,` / `.` keys; pauses playback and seeks frame-exact.

**Audio scrub**:
Sample-accurate audio that tracks the pointer during any timeline drag: motion-gated (silent when the pointer holds still ≥120ms), pitch-locked (playback rate always 1.0), and glued to the cursor (each motion tick plays a short window ending at the current cursor, dropping audio skipped by fast drags). Driven by an AVAudioEngine over a hi-fi PCM buffer decoded once on open.
_Avoid_: jog, shuttle, preview audio

**Visible window**:
The time range the timeline currently displays; equals the full duration at zoom 1×.

**Free pan**:
Manual horizontal scrolling of the visible window when zoomed. Panning detaches the window from the playhead; it re-attaches (playhead-follow) during playback.
_Avoid_: playhead-centered zoom (superseded)

**Zoom anchor**:
The time under the cursor when zooming with ⌘+scroll/pinch; that time stays put while the window scales around it.

**Border**:
A segment's start or end edge on the timeline. Always grabbable within a ±5px zone (resize cursor on hover); dragging it resizes the segment while the video scrubs along. When borders overlap, the nearest wins.
_Avoid_: handle, edge marker

**Selected segment**:
The segment last clicked on the timeline; clicking also seeks to the click point. Selection enables per-segment actions (context menu); it is not required for border grabs.

**Bucket**:
One column of the waveform: the peak and RMS of the audio samples it spans. Extracted densely once (~20k per file); the renderer downsamples the visible slice to pixel density.
