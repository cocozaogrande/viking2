shader_type spatial;
render_mode cull_front, unshaded, shadows_disabled, fog_disabled;

// The drawn outline: the same mesh, swollen a little and seen from inside.
uniform float width = 0.0012;

void vertex() {
	float far = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	// Lines on the face are thin already.
	VERTEX += NORMAL * width * clamp(far * 0.42, 0.55, 3.2) * step(0.25, COLOR.a) * (COLOR.a > 0.55 && COLOR.a < 0.65 ? 0.0 : 1.0) * (COLOR.a > 0.85 && COLOR.a < 0.95 ? 0.35 : 1.0);
}

void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * 0.10;
}
