#!/usr/bin/env bash
# usage: build_extension.sh [linux] [web] [windows]
# Needs GODOT_CPP (a godot-cpp checkout) and, for web, EMSDK 4.0.20.
set -euo pipefail
cd "$(dirname "$0")/../extension"
for target in "${@:-linux}"; do
  case "$target" in
    linux) scons -j"$(nproc)" -s platform=linux target=template_debug ;;
    web)
      # shellcheck disable=SC1091
      source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1
      scons -j"$(nproc)" -s platform=web target=template_release threads=no lto=none ;;
    windows) scons -j"$(nproc)" -s platform=windows use_mingw=yes target=template_release lto=none ;;
    *) echo "unknown target $target" >&2; exit 2 ;;
  esac
done
