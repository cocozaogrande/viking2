class_name ArenaThemes
extends RefCounted
## What makes one arena differ from another. The ring, the rocks and the rules are the same everywhere.

const ORDER: Array[String] = ["snow", "forest", "shore", "fjord"]

const ALL := {
	"snow": {
		"look": 1, "near": 60.0, "sun": Vector3(0.62, 0.42, -0.55), "sun_color": Color(1.0, 0.93, 0.80), "sun_energy": 1.55, "ambient": 0.95,
		"rim": Color(0.55, 0.72, 1.0), "fog": Color(0.60, 0.74, 0.95), "fog_density": 0.0005, "gain": 1.45, "warmth": 0.0,
		"sky": {"zenith": Vector3(0.075, 0.21, 0.55), "zenith_sun": Vector3(0.16, 0.31, 0.62), "cool": Vector3(0.42, 0.62, 0.90), "dusk": Vector3(0.50, 0.68, 0.92), "warm": Vector3(0.78, 0.86, 0.96),
			"halo": Vector3(0.50, 0.46, 0.38), "core": Vector3(1.0, 0.95, 0.85), "shade": Vector3(0.50, 0.60, 0.76), "shade_sun": Vector3(0.62, 0.68, 0.80), "lit_side": Vector3(1.05, 1.10, 1.18), "lit_sun": Vector3(1.30, 1.28, 1.22), "cover": -0.07},
		"cap": Vector3(0.50, 0.56, 0.68), "cap_low": 0.26, "stone": 0.55, "foot": Vector3(0.62, 0.68, 0.78),
		"grass": 0.30, "grass_a": Color(0.42, 0.24, 0.13), "grass_b": Color(0.62, 0.45, 0.25),
		"mist": Color(0.86, 0.92, 1.0, 0.16), "water": false, "stones": 0.9,
		"dust": Color(0.93, 0.96, 1.0, 0.55), "shade": Color(0.045, 0.085, 0.20), "shade_alpha": 0.55, "field": Vector2(1.0, 1.22), "wisps": 1.0,
	},
	"forest": {
		"look": 2, "near": 44.0, "sun": Vector3(0.60, 0.62, -0.50), "sun_color": Color(1.0, 0.82, 0.52), "sun_energy": 2.5, "ambient": 1.35,
		"rim": Color(0.50, 0.66, 1.0), "fog": Color(0.34, 0.45, 0.50), "fog_density": 0.0062, "gain": 1.5, "warmth": 1.0, "rim_energy": 0.15,
		"sky": {"zenith": Vector3(0.20, 0.36, 0.58), "zenith_sun": Vector3(0.45, 0.48, 0.48), "cool": Vector3(0.38, 0.52, 0.62), "dusk": Vector3(0.50, 0.58, 0.58), "warm": Vector3(1.25, 0.98, 0.58),
			"halo": Vector3(1.0, 0.72, 0.36), "core": Vector3(1.0, 0.85, 0.5), "shade": Vector3(0.42, 0.50, 0.58), "shade_sun": Vector3(0.70, 0.62, 0.48), "lit_side": Vector3(0.85, 0.90, 0.92), "lit_sun": Vector3(1.4, 1.15, 0.75), "cover": 0.0},
		"cap": Vector3(0.10, 0.135, 0.030), "cap_low": 0.42, "stone": 0.95, "foot": Vector3(0.20, 0.10, 0.035),
		"grass": 0.75, "grass_a": Color(0.55, 0.62, 0.22), "grass_b": Color(0.85, 0.72, 0.28),
		"mist": Color(0.50, 0.66, 0.78, 0.30), "water": false, "stones": 0.5,
		"dust": Color(0.45, 0.34, 0.22, 0.34), "shade": Color(0.02, 0.016, 0.022), "shade_alpha": 0.55, "field": Vector2(0.95, 1.30), "wisps": 0.0,
	},
	"shore": {
		"look": 3, "near": 60.0, "sun": Vector3(0.62, 0.50, -0.60), "sun_color": Color(0.92, 0.96, 1.0), "sun_energy": 1.25, "ambient": 1.25,
		"rim": Color(0.80, 0.88, 1.0), "fog": Color(0.40, 0.42, 0.45), "fog_density": 0.0042, "gain": 1.45, "warmth": 0.0,
		"sky": {"zenith": Vector3(0.20, 0.21, 0.225), "zenith_sun": Vector3(0.36, 0.37, 0.38), "cool": Vector3(0.46, 0.475, 0.49), "dusk": Vector3(0.48, 0.49, 0.50), "warm": Vector3(0.86, 0.87, 0.87),
			"halo": Vector3(0.42, 0.42, 0.41), "core": Vector3(0.35, 0.35, 0.34), "shade": Vector3(0.17, 0.18, 0.195), "shade_sun": Vector3(0.30, 0.31, 0.32), "lit_side": Vector3(0.62, 0.64, 0.66), "lit_sun": Vector3(1.05, 1.06, 1.05), "cover": 0.12},
		"cap": Vector3(0.060, 0.064, 0.060), "cap_low": 0.50, "stone": 0.80, "foot": Vector3(0.030, 0.032, 0.036),
		"grass": 0.12, "grass_a": Color(0.30, 0.31, 0.27), "grass_b": Color(0.45, 0.45, 0.40),
		"mist": Color(0.66, 0.68, 0.70, 0.42), "water": true, "stones": 1.6,
		"dust": Color(0.42, 0.44, 0.47, 0.32), "shade": Color(0.010, 0.012, 0.016), "shade_alpha": 0.50, "field": Vector2(0.85, 2.5), "wisps": 0.0, "fade": 0.82,
	},
	"fjord": {
		"look": 0, "near": 60.0, "sun": Vector3(0.80, 0.27, -0.54), "sun_color": Color(1.0, 0.74, 0.50), "sun_energy": 2.1, "ambient": 1.55,
		"rim": Color(0.55, 0.70, 1.0), "fog": Color(0.42, 0.48, 0.58), "fog_density": 0.0021, "sky": {},
		"cap": Vector3(0.085, 0.10, 0.032), "cap_low": 0.50, "stone": 1.0, "foot": Vector3(0.075, 0.052, 0.034),
		"grass": 1.0, "grass_a": Color(0.50, 0.55, 0.42), "grass_b": Color(0.72, 0.62, 0.45),
		"mist": Color(0.56, 0.60, 0.68, 0.24), "water": true, "stones": 1.0,
		"dust": Color(0.42, 0.36, 0.30, 0.34), "shade": Color(0.012, 0.014, 0.026), "shade_alpha": 0.58, "field": Vector2(0.72, 2.4), "wisps": 0.0,
	},
}


static func current() -> String:
	return ORDER[Settings.values.arena]


## The land outside the ring. The fjord has its own carved map, see tools/assets/build_landscape.py.
static func height(name: String, noise: FastNoiseLite, x: float, z: float) -> float:
	var r := Vector2(x, z).length()
	var out := smoothstep(17.0, 36.0, r)
	match name:
		"snow":
			var h := out * maxf(0.0, noise.get_noise_2d(x * 5.5, z * 5.5)) * 4.2
			h += smoothstep(110.0, 400.0, r) * (9.0 + 26.0 * noise.get_noise_2d(x * 0.9 + 300.0, z * 0.9))
			for c: Array in [[-196.0, 205.0, 190.0, 118.0], [-330.0, 70.0, 130.0, 58.0], [-80.0, 350.0, 120.0, 44.0]]:
				var d := Vector2(x - c[0], z - c[1])
				var k := clampf(1.0 - d.length() / c[2], 0.0, 1.0)
				if k > 0.0:
					var ribs := sin(d.angle() * 11.0 + 5.0 * noise.get_noise_2d(x * 1.4, z * 1.4))
					h += minf(c[3] * pow(k, 1.45) * (1.0 + 0.13 * ribs * (1.0 - k)), c[3] * 0.86 + 5.0 * noise.get_noise_2d(x * 3.0, z * 3.0))
			return h
		"forest":
			return out * (0.5 + 1.8 * noise.get_noise_2d(x * 3.2, z * 3.2)) + smoothstep(45.0, 190.0, r) * (9.0 + 16.0 * noise.get_noise_2d(x, z))
		_:
			var edge := 23.5 + 5.0 * noise.get_noise_2d(x * 3.0, z * 3.0)
			var h := -7.0 * smoothstep(edge, edge + 15.0, r) + out * 1.1 * noise.get_noise_2d(x * 9.0, z * 9.0)
			# Walls of rock stand out of the sea on the side away from the sun and leave a gap.
			var away := Vector2(x, z).normalized().dot(Vector2(-0.72, 0.69)) + 0.45 * noise.get_noise_2d(x * 0.8, z * 0.8)
			var wall := smoothstep(118.0, 172.0, r + 60.0 * noise.get_noise_2d(x * 1.6, z * 1.6)) * smoothstep(-0.12, 0.22, away)
			return h + wall * (82.0 + 95.0 * noise.get_noise_2d(x * 1.1 + 90.0, z * 1.1) + 22.0 * absf(noise.get_noise_2d(x * 5.0, z * 5.0)))
