# Plan

| Phase | Content | Status |
|---|---|---|
| P0 | Core, tests, data tables, engine bridge, docs, CI | done |
| P1 | One arena, Eirik against Torvald, all combat rules, executions, AI, camera, HUD, menus, training, sound | playable; GPU frame rate open |
| P2 | Remaining weapons and fighters, thrown weapons, guided tutorial, stick camera control, recorded voices | next |
| P3 | Allies, orders on the D-pad, shield wall, Stamford Bridge | |
| P4 | Open world | |
| P5 | Battles, bosses, quests | |
| P6 | Performance, accessibility, installer | |

P2 order: data for a weapon -> its blade paths and tests -> its model -> balance soak -> AI style.
Allies (P3) need the core to hold more than two fighters; `World::f` is a pair today.
