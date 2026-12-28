# SKJALDBORG

Original 3D Viking Age duel game. C++20 deterministic core, Godot 4.7 front end, playable on the web and Windows.
Read `docs/STATE.md` first when resuming, and update it before ending.

## Commands
```bash
cmake -S . -B build -G Ninja && cmake --build build     # core, tests, bots
ctest --test-dir build --output-on-failure              # unit tests and a short bot soak
./build/bot_soak --duels 12000 --check                  # balance and softlocks
GODOT_CPP=... EMSDK=... tools/build_extension.sh linux web windows
GODOT=... tools/export.sh web windows                   # writes out/web and out/windows
godot --path game                                       # run (needs the linux extension)
godot --headless --path game --fixed-fps 60 tests/flow_test.tscn
godot --headless --path game --fixed-fps 60 tests/soak_test.tscn -- <seed> <minutes>
node tools/web/smoke.js out/web <screenshot dir> [--touch]
tools/publish_web.sh                                    # pushes out/web to the web-dist branch
```
Enable the hook once per clone: `git config core.hooksPath .githooks`.

## Modules
- `core/`: rules, AI, input buffer, camera. No engine types. `sim` is the only owner of game state.
- `extension/`: `SkjaldDuel`, the only bridge between the core and Godot.
- `game/data/*.csv`: every tuning number and every player-facing text.
- `game/scripts/main.gd`: flow, events to sound and light, cameras. `fighter_view.gd`: procedural animation.
  `menus.gd`, `hud.gd`, `touch_controls.gd`, `player_input.gd`, `arena.gd`, `vfx.gd`, `sfx.gd`, `settings.gd`.
- `tools/assets/`: Python that generates models, textures and sound. Edit the generator, not the output.

## Conventions
- Metres, radians, Y up. Yaw 0 looks at +Z, +90 degrees at +X. `CameraPose.look` is a direction.
- The core steps at 60 Hz. Rendering interpolates and never changes the state.
- Code, comments, docs and commits in English. Player text in `strings.csv`, pt_BR first, en_US second.
- Assets: self-made or under a licence that allows commercial use, listed in `docs/CREDITS.md`.
- Stand-ins are tagged PLACEHOLDER. Every fix gets a regression test. Never disable a test.

## Gates
P0 done. P1 playable; the 60 FPS check on a real GPU is open. P2 to P6 not started. Details in `docs/PLAN.md`.
