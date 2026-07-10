#!/bin/bash
# Probe a video's streams + keyframes with the cutter CLI.
#
# @raycast.schemaVersion 1
# @raycast.title Cutter Probe
# @raycast.mode fullOutput
# @raycast.packageName Cutter
# @raycast.icon 🔎
# @raycast.argument1 { "type": "text", "placeholder": "video path" }
#
# @raycast.description Print stream info + keyframes as JSON.
# @raycast.author kacper

FILE="${1/#\~/$HOME}"
cutter probe "$FILE"
