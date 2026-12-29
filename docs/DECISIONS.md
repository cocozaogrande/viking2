# Decisions

1. **Godot 4.7 instead of Unreal.** The owner allowed it, and a web build was required. Rules stay engine-neutral in C++.
2. **Compatibility renderer.** The only one that runs in browsers. One look for web and desktop.
3. **Procedural animation driven by the blade path.** No licensed motion capture was available, and the visible blade
   always matches the hit test.
4. **Camera.** Near-side offset 32 degrees (18 in the brief) and longer boom (3.7 m base, 4.0 m minimum), because the near fighter
   covered the far one. Field of view is horizontal.
5. **Extra inputs.** Left and right on the D-pad kick and grab, beside the two-button chords, until orders need them (P3).
6. **Posture** starts to recover after 75 ticks, otherwise breaks almost never happened between good players.
7. **Dane axe damage** was lowered until both fighters won 41 to 55 percent.
8. **Voices are synthesised** and tagged PLACEHOLDER. A paid service was connected, but spending needs the owner's word.
9. **Web build on the `web-dist` branch.** Hosting serves static files and needs no build step.
10. **Training refills health and fury** so executions can be practised.

## Agility pass

- Space jumps, Shift dashes. Jump 2.5 m, faster fall, lower on a short press, second jump in the air, one air dash. A second tap within
  13 ticks of the first is a dash, a later one is the second jump, so both moves live on one key.
- A dash is 4.2 m in 14 ticks and passes through the opponent. Hits are tested against the place it left, which keeps the perfect dodge.
- Four rocks inside the ring can be climbed (kPlatforms in sim.h, ROCKS in arena.gd: keep them equal).
- The warriors wear tunics, cloaks and visible hair. No helmets or mail. The armour columns in warriors.csv still drive damage.

## Scenery pass

- The land is an eroded height map baked by `tools/assets/build_landscape.py`; its normal map carries relief finer than the mesh.
- Near spruces are built from bough cards, trees beyond 60 m are two crossed pictures. Grass, trees and gusts share one wind.
- Clouds stand still: a moving sky would make the engine redraw the sky light every frame.
- The Compatibility renderer (WebGL2) has no volumetric fog, SDFGI or TAA. Haze banks, a baked open-sky map and a screen-space ray
  pass (high quality and up) stand in for them.
- Missing: footprints, contact shadows, light from the flames on the haze, trees that cast shadows.

## Combos and air fighting

- Ground string: four lights with the sword, three hits with the axe. Heavy after the second light, or heavy while guarding, launches.
- After a launcher, jump (or light) leaps to where the victim will be. Up to three air lights, then heavy slams to the ground.
- New state `Launched`. It falls slowly; the attacker does too while `hover` lasts. Both ends are deterministic and hashed.
- A hit on someone in the air now juggles instead of knocking down at once. The eighth hit of a combo always ends it; damage fades by
  `comboFade` from the fifth hit on. A victim left alone for `airTech` ticks can dash out.
- Axe damage was lowered again (`moves.csv`) to keep every pairing within 40 to 60 percent over 10,000 bot duels.

## Drawn look, spears and throws

- The lead is Kári, an original character: a young spear fighter with tied dark hair, a sea-blue cloak and painted cheeks.
- Fighters are cel-shaded with flat vertex colours; alpha says the material (`toon.gdshader`). No fighter textures but the shields.
- Everyone carries three throwing spears. A spear in flight is part of the hashed world state, can be blocked, parried or dodged,
  and one comes back every four seconds.
- A grab lifts the opponent overhead and hurls them where the stick points.
- Missed attacks may flow into the next one late in the recovery, so mashing makes a string even out of range.

## Faces

- Eyes, brows, nose shading, mouth and marks are drawn as thin patches cast onto the front of the head (`Fighter.decal`). The sockets
  and lips of the base mesh are closed first, and the faces that fold inward are dropped, or the outline pass paints them black.
- Four blend shapes, `blink`, `anger`, `pain` and `shout`, live on a separate small mesh so the body does not pay for them.
  `FighterView._express` picks them from the fight state.

- **Arenas are looks, not rules.** `arena_themes.gd` holds sun, sky, ground and weather for snow, forest, shore and fjord. The ring, the fence and the four rocks are identical, so the core and the balance stay untouched. Snow is the default, the fjord comes last. All new textures are generated in this repository.
