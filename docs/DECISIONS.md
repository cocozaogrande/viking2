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
