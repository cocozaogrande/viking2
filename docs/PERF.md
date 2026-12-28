# Performance

The development machine has no GPU, so **the 60 FPS target has not been measured**. In software rendering the browser
runs at about 3 FPS, which says nothing about real hardware.

- Web download: about 62 MB on disk, compressed in transit.
- Core: 12,000 duels, about 80 game hours, simulate in 5 s on 4 threads.
- Quality presets: low, medium, high, ultra. Phones start on low, browsers on medium, desktop on high.
- When frames take longer than 1/48 s the 3D resolution drops in steps, never below half.

To measure: start training, press F4 and read FPS in each preset at 1920x1080. Record p50 and p95 here.
