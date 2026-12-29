shader_type spatial;
render_mode unshaded, cull_disabled, skip_vertex_transform, shadows_disabled, fog_disabled, depth_draw_never;
stencil_mode read, write, compare_not_equal, 7;

// The fighter pressed flat onto the floor along the sunlight. The stencil keeps overlapping limbs from darkening twice.
instance uniform float floor_y = 0.0;
instance uniform float reach = 1.0;  // shorter on top of a rock, where a long shadow would hang in the air
uniform vec2 slant = vec2(-2.2, 1.49);
uniform vec4 color = vec4(0.012, 0.014, 0.026, 0.58);

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w.xz += slant * max(0.0, w.y - floor_y) * reach;
	w.y = floor_y + 0.014;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
}

void fragment() {
	ALBEDO = color.rgb;
	ALPHA = color.a;
}
