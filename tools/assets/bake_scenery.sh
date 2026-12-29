#!/bin/bash
# Paints the backdrop and the lit field. Run after changing the land, the trees, the props or the sun.
# usage: GODOT=... tools/assets/bake_scenery.sh <snow|forest|shore|fjord>   (needs xvfb-run on machines without a screen)
set -e
cd "$(dirname "$0")/../.."
arena=$1
tmp=$(mktemp -d)
run() { xvfb-run -a -s "-screen 0 640x360x24" "${GODOT:-godot}" --path game --rendering-driver opengl3 --audio-driver Dummy --fixed-fps 60 --resolution 640x360 scenes/bake.tscn -- "$tmp" "$1" "$arena"; }
run far & run ground & wait
python3 tools/assets/pack_bake.py "$tmp" game/assets/tex "$arena"
cp -r "$tmp" ${KEEP:-/dev/null} 2>/dev/null || true
rm -r "$tmp"
