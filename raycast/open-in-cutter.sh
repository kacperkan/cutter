#!/bin/bash
# Open a video (or a .cutter.json plan) in the Cutter app.
#
# @raycast.schemaVersion 1
# @raycast.title Open in Cutter
# @raycast.mode silent
# @raycast.packageName Cutter
# @raycast.icon 🎬
# @raycast.argument1 { "type": "text", "placeholder": "video or plan path" }
#
# @raycast.description Open a video or a Cutter plan in the Cutter app.
# @raycast.author kacper

FILE="${1/#\~/$HOME}"
open -a Cutter "$FILE"
