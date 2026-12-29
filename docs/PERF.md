# Performance

The development machine has no GPU, so **the 60 FPS target has not been measured**. In software rendering the browser
runs at about 3 FPS, which says nothing about real hardware.

- Web download: about 62 MB on disk, compressed in transit.
- Core: 12,000 duels, about 80 game hours, simulate in 5 s on 4 threads.
- Quality presets: low, medium, high, ultra. Phones start on low, browsers on medium, desktop on high.
- When frames take longer than 1/48 s the 3D resolution drops in steps, never below half.

To measure: start training, press F4 and read FPS in each preset at 1920x1080. Record p50 and p95 here.

## Second pass: the web build lagged on a real machine

A recording from a player showed about 22 distinct frames per second. Same scene, 1280x720, medium quality, software renderer
(no GPU here, so only the ratio means something), mean of four moments of a fight:

| | before | after |
|---|---|---|
| time per drawn frame | 736 ms | 225 ms |
| primitives | 756,000 | 342,000 |
| draw calls | 324 | 206 |

What changed: shell fur and mail replaced by opaque hair locks and cloth; the crowd is welded to a coarse grid and casts no shadow;
fewer trees, none casting shadows; medium quality uses one shadow split, no MSAA and 0.8 scale. When the frame rate stays low the game
now also drops glow, half the grass and half the torches, not only resolution. The effect of each item was not measured separately.
Not measured: real frame rate on any GPU or phone.

## Third pass: scenery

`game/scenes/bookmarks.tscn` photographs six fixed places and prints the cost. Medium quality, software renderer, mean of the six:
primitives went from about 280,000-347,000 to 306,000-380,000 and time per frame from 143-178 ms to 164-212 ms, so the new scenery costs
roughly 15 to 20 percent more. High quality has 372,000-551,000 primitives and 174-349 draws. Real frame rates are still not measured.
Low frame rates also hide the haze banks now.

## Fourth pass: drawn look

Each fighter is one surface with one material and vertex colours, plus an outline pass. The model files went from 8 and 10 MB to about
2 MB each. Same six places, medium quality, software renderer: 290,000-432,000 primitives, 89-179 draw calls, 168-205 ms per frame.
Time per frame is about the same as before here; fighters are no longer the main cost, the scenery is. Medium now has 2x MSAA, dropped
together with the outline when the frame rate stays low. Real frame rates are still not measured.

## Fifth pass: 14 FPS reported on a real machine

`game/scenes/cost.tscn -- <quality>` hides one part at a time and prints what each costs. It showed two causes: the two fighters were
336,000 of 429,000 primitives (each triangle drawn for colour, outline, sun and shadow map), and the ground shader took about half the time.

- Everything beyond 60 m is a painted backdrop, and the light and shadows on the field are in its textures. `tools/assets/bake_scenery.sh`
  renders both; run it again after changing the land, trees, props or sun.
- No shadow maps while playing. Fighters press their own mesh onto the ground (`ground_shadow.gdshader`).
- Fighters have about half the triangles (`fast_simplification` in `build_fighters.py`).
- The 3D picture has a pixel budget per quality level, so a 4K window does not cost nine times 720p.
- When frames stay slow, multisampling (over half of what is left in software) gives way to a filter in the screen pass, the
  outline goes (thinner than a pixel, it broke into dots), and the resolution stops at 0.6.
- A browser without graphics acceleration gets a notice.

The user still saw no change. In software at 1080p with every saving on, the screen pass alone was a third of the frame: it ran at the
window's full size, whatever the 3D scale. So in a browser the whole canvas now shrinks (`SHARES` in `main.gd`, `drawShare` in the page),
down to half per side, and is never above 2.1 megapixels. The main thread needs 12-14 ms per frame, so drawing is the limit.
Measured in software at 1920x1080: 2.3 before, 4.5 frames per second after. When slow, or with F8, the game shows its frame rate, canvas size and graphics chip.

Real frame rates are still not measured here.

## Arenas (three new ones)

Every arena is painted the same way: `tools/assets/bake_scenery.sh <snow|forest|shore|fjord>` writes `<arena>_backdrop_*` and `<arena>_field_*`.
Only one arena exists at a time. Snow, leaves, drizzle and birds move in vertex shaders, so they cost no processor time.
Still props and the crowd are joined into a few meshes at start, and the interface is one triangle batch, to cut draw calls in the browser.
The picture only stays smaller when that buys at least 12% in frame time, otherwise the sharpness returns (`_judge` in main.gd).
