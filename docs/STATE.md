# State

**Works:** P1 slice with four arenas (snow, forest, shore, fjord), live at https://skjaldborg-ten.vercel.app (project `skjaldborg`, branch `web-dist`). Duel, training, watch,
two players with a gamepad, keyboard, mouse, touch, pt_BR and en_US. The Windows export builds but was never run.

**Checked:** 45 core tests (also with sanitizers), 10,000 bot duels per run, 143 flow checks, 76 minutes of game soak,
browser smoke test with keys and touch.

**Not checked:** frame rate on a GPU, real phones, a physical gamepad, sound by ear, public access to the site from
outside the owner's account.

**Next:** handle the independent QA audit, measure frame rate, then P2 in `PLAN.md`.
