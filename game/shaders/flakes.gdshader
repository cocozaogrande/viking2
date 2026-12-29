shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never, skip_vertex_transform;

// Snow, falling leaves and drizzle. The graphics chip moves them: the processor does nothing per flake or per frame.
// Every instance keeps its own random numbers in place of a position, and the cloud of them follows the camera.
uniform sampler2D tex : source_color, repeat_disable;
uniform vec3 box = vec3(26.0, 9.0, 26.0);
uniform vec3 wind = vec3(1.2, -1.3, 0.5);
uniform float size = 0.05;
uniform float flutter = 0.35;
uniform bool tumble = false;
uniform bool disc = false;
uniform vec3 stretch = vec3(1.0);

varying float seen;

void vertex() {
	vec3 seed = MODEL_MATRIX[3].xyz;
	float own = 0.65 + 0.7 * fract(seed.x * 57.3 + seed.z * 13.1);
	// Gusts push everything along together.
	float gust = 0.35 * sin(TIME * 0.31) + 0.25 * sin(TIME * 0.83 + 1.0);
	vec3 p = seed * box + wind * own * TIME + vec3(wind.x, 0.0, wind.z) * gust * 2.2;
	p += vec3(sin(TIME * 1.7 * own + seed.z * 40.0), 0.3 * sin(TIME * 2.3 + seed.x * 31.0), cos(TIME * 1.3 * own + seed.x * 40.0)) * flutter;
	vec3 low = vec3(CAMERA_POSITION_WORLD.x - box.x * 0.5, 0.0, CAMERA_POSITION_WORLD.z - box.z * 0.5) - INV_VIEW_MATRIX[2].xyz * vec3(box.x, 0.0, box.z) * 0.38;
	p = mod(p - low, box) + low;
	vec3 v = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	vec3 inside = (p - low) / box;
	seen = smoothstep(0.35, 1.3, -v.z) * smoothstep(0.0, 0.1, inside.x) * smoothstep(1.0, 0.9, inside.x) * smoothstep(0.0, 0.1, inside.z) * smoothstep(1.0, 0.9, inside.z) * smoothstep(1.0, 0.92, inside.y);
	vec3 corner = VERTEX * stretch * size * (0.45 + 1.3 * pow(fract(seed.y * 91.7), 3.0));
	if (tumble) {
		float a = TIME * (1.2 + own) + seed.x * 60.0;
		float b = TIME * 0.9 * own + seed.z * 60.0;
		corner = vec3(corner.x * cos(a), corner.x * sin(a) * sin(b) + corner.y * cos(b), corner.x * sin(a) * cos(b) - corner.y * sin(b));
	}
	VERTEX = v + corner;
}

void fragment() {
	vec4 c = COLOR;
	if (disc) {
		c.a *= smoothstep(0.5, 0.28, length(UV - 0.5));
	} else {
		c *= texture(tex, UV);
	}
	ALBEDO = c.rgb;
	ALPHA = c.a * seen;
}
