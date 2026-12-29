shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never, skip_vertex_transform;

// A shaft of sunlight between the trees. It stands along the sunlight and turns its broad side to the camera.
uniform vec3 sun = vec3(0.6, 0.6, -0.5);
uniform vec3 tint : source_color = vec3(1.0, 0.80, 0.45);
uniform float strength = 0.34;
varying float shine;

void vertex() {
	vec3 foot = MODEL_MATRIX[3].xyz;
	float wide = MODEL_MATRIX[0].x;
	float tall = MODEL_MATRIX[1].y;
	vec3 axis = normalize(sun);
	vec3 side = normalize(cross(axis, foot - CAMERA_POSITION_WORLD + axis * 3.0));
	vec3 w = foot + axis * (VERTEX.y + 0.5) * tall + side * VERTEX.x * wide;
	shine = (0.65 + 0.35 * sin(TIME * 0.45 + foot.x * 1.7)) * smoothstep(4.0, 9.0, distance(CAMERA_POSITION_WORLD, foot));
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
}

void fragment() {
	float across = abs(UV.x - 0.5) * 2.0;
	float soft = smoothstep(1.0, 0.25, across) * smoothstep(0.0, 0.35, UV.y) * smoothstep(1.0, 0.72, UV.y);
	ALBEDO = tint * soft * shine * strength;
}
