shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, skip_vertex_transform;

// Seabirds circling, wings beating. Moved by the graphics chip alone.
void vertex() {
	vec3 seed = MODEL_MATRIX[3].xyz;
	float a = TIME * (0.05 + 0.05 * seed.x) + seed.z * TAU;
	float far = 20.0 + 38.0 * seed.x;
	vec3 at = vec3(sin(a) * far, 9.0 + 17.0 * seed.y + sin(TIME * 0.6 + seed.x * 30.0) * 1.2, cos(a) * far) + vec3(22.0, 0.0, -20.0);
	float glide = smoothstep(-0.2, 0.5, sin(TIME * 0.5 + seed.y * 40.0));
	float beat = sin(TIME * (6.0 + 3.0 * seed.x) + seed.z * 50.0) * 0.55 * glide + 0.18;
	vec3 along = vec3(cos(a), 0.0, -sin(a));
	vec3 side = vec3(sin(a), 0.0, cos(a));
	float size = 0.7 + 0.5 * seed.y;
	at += (along * VERTEX.z + side * VERTEX.x + vec3(0.0, abs(VERTEX.x) * beat, 0.0)) * size;
	VERTEX = (VIEW_MATRIX * vec4(at, 1.0)).xyz;
}

void fragment() {
	ALBEDO = vec3(0.022, 0.024, 0.028);
}
