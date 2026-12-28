# Architecture

```
devices -> PlayerInput -> SkjaldDuel (extension) -> skjald_core (60 Hz) -> state + events
                                                                          |        |
                                                          FighterView, HUD, camera  Sfx, Vfx
```

- `skjald_core` is plain C++20 with no engine types. A fixed step at 60 Hz keeps replays identical at any frame rate.
  Contracted multiply-add is off so the state hash does not depend on the CPU.
- The AI reads delayed observations of the same state a player sees and answers with the same input frames.
- `SkjaldDuel` owns the world, the stepper, the bots and the camera. Presses are latched until the next step.
- `FighterView` turns the state into a pose. Weapon hands follow the blade path that the hit test uses, so what is seen
  is what hits. Feet stay planted and step when the body leaves them.
- `main.gd` maps events to sound, particles, shake and slow motion. Slow motion scales time given to the core.
- Web build: single-threaded, extension as a side module, so no special HTTP headers are needed.
