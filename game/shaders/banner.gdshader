shader_type spatial;
render_mode cull_disabled;

uniform vec3 color_a : source_color;
uniform vec3 color_b : source_color;
uniform sampler2D weave : repeat_enable, filter_linear_mipmap;

void vertex() {
	float k = UV.y;
	float w = sin(TIME * 2.6 + UV.x * 5.0 + UV.y * 3.0) * 0.13 + sin(TIME * 4.3 + UV.y * 7.0) * 0.05;
	VERTEX.z += w * k;
	VERTEX.x += sin(TIME * 1.4) * 0.07 * k;
}

void fragment() {
	vec2 p = vec2(UV.x * 2.0 - 1.0, UV.y * 2.0 - 0.72);
	float cut = 1.0 - 0.16 * abs(sin(UV.x * 3.0 * PI));
	if (UV.y > cut) {
		discard;
	}
	// Raven cross: a plain, invented device.
	float ring = smoothstep(0.03, 0.0, abs(length(p * vec2(1.0, 1.25)) - 0.55) - 0.06);
	float bar = smoothstep(0.02, 0.0, min(abs(p.x), abs(p.y)) - 0.07) * step(length(p * vec2(1.0, 1.25)), 0.55);
	float edge = step(0.88, abs(p.x));
	vec3 c = mix(color_a, color_b, clamp(ring + bar + edge, 0.0, 1.0));
	ALBEDO = c * texture(weave, UV * vec2(3.0, 5.0)).rgb * 1.2;
	ROUGHNESS = 0.95;
	BACKLIGHT = c * 0.4;
}
