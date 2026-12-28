#!/usr/bin/env bash
# usage: export.sh [web] [windows]   (GODOT points at the editor binary; the extension must be built)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
godot="${GODOT:-godot}"
"$godot" --headless --path "$root/game" --import >/dev/null 2>&1 || true
for target in "${@:-web}"; do
  case "$target" in
    web) mkdir -p "$root/out/web"; "$godot" --headless --path "$root/game" --export-release Web "$root/out/web/index.html" ;;
    windows) mkdir -p "$root/out/windows"; "$godot" --headless --path "$root/game" --export-release Windows "$root/out/windows/Skjaldborg.exe" ;;
    *) echo "unknown target $target" >&2; exit 2 ;;
  esac
done
