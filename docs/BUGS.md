# Known issues

- A planted foot can drift more than 3 cm in rare moments (p95 0.0 cm, worst seen 48 cm).
- Voices are synthesised PLACEHOLDERs.
- Missing from the brief: thrown weapon on RT, orders on the D-pad, stick camera control, sensitivity and invert options.

Fixed, with a test: touches on empty menu gaps were swallowed (`flow_test.gd`).

## Audit, second pass

Fixed: endless flight by air attacks, held guard ignored after other actions, simple controls cancelling their own charge, effects of
broken shield / posture / death on the wrong fighter, script error on a double knockout, gamepad A/B dead in menus, sparring dummy asleep
after a round, wrong text for the feint.
Open: settings files with out-of-range numbers are accepted; two-button gamepad chords need both presses in the same frame; FOV option at
-10 breaks framing; the camera avoids the rocks but does not know them when it plans a shot; worst single planted-foot slip 11 cm.

- Open: the flow test of the scenery pass reported one planted foot drifting 83 cm (p95 0.0 cm, earlier worst 11 cm). Not investigated.
- Fixed, with tests: light attacks while walking forward had no follow-up, and missed attacks never continued a string.
