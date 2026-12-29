shader_type spatial;
render_mode unshaded, shadows_disabled, depth_draw_never;

// A print pressed into the snow: blue inside, a bright rim on the side toward the sun.
void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	p.x *= 1.0 + 0.25 * p.y;
	float d = length(p);
	ALBEDO = mix(vec3(0.30, 0.40, 0.60), vec3(0.95, 0.97, 1.0), smoothstep(0.66, 0.84, d) * step(0.0, p.x));
	ALPHA = smoothstep(1.0, 0.80, d) * 0.45 * COLOR.a;
}
