#!/bin/bash
# Cut one segment out of a video losslessly (frame-exact smart cut).
#
# @raycast.schemaVersion 1
# @raycast.title Cutter Cut Segment
# @raycast.mode fullOutput
# @raycast.packageName Cutter
# @raycast.icon ✂️
# @raycast.argument1 { "type": "text", "placeholder": "video path" }
# @raycast.argument2 { "type": "text", "placeholder": "start-end (e.g. 1:23-2:34)" }
#
# @raycast.description Extract a segment; output lands in a folder named after the video.
# @raycast.author kacper

FILE="${1/#\~/$HOME}"
cutter cut "$FILE" --seg "$2" --smart
