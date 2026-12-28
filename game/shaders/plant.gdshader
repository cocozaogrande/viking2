shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;

// Leaves, needles and grass. One wind blows over the whole field; its gusts travel and can be seen in the grass.
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float sway = 0.12;
uniform float gust = 0.0;   // how much a gust brightens the blades it bends
uniform float root = 1.0;   // brightness at the ground, where light hardly reaches
uniform vec3 tint : source_color = vec3(1.0);

varying float light;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float front = dot(w.xz, vec2(0.83, 0.55));
	float wave = 0.5 + 0.5 * sin(front * 0.22 - TIME * 1.9 + sin(w.z * 0.13 + TIME * 0.3) * 1.6);
	wave *= wave;
	float k = VERTEX.y * VERTEX.y * sway;
	float shiver = sin(TIME * 4.3 + w.x * 2.1 + w.z * 1.7) * 0.25;
	vec3 push = (vec3(0.83, 0.0, 0.55) * (wave * 1.5 + shiver * (0.3 + wave))) * k;
	VERTEX += push * mat3(MODEL_MATRIX) / dot(MODEL_MATRIX[1].xyz, MODEL_MATRIX[1].xyz) * length(MODEL_MATRIX[1].xyz);
	light = mix(root, 1.0, clamp(VERTEX.y * 1.4, 0.0, 1.0)) * (1.0 + gust * wave * VERTEX.y);
}

void fragment() {
	vec4 c = texture(tex, UV);
	// Small mip levels lose coverage, so distant trees would thin out.
	vec2 size = vec2(textureSize(tex, 0));
	vec2 dx = dFdx(UV * size);
	vec2 dy = dFdy(UV * size);
	float mip = max(0.0, 0.5 * log2(max(dot(dx, dx), dot(dy, dy))));
	if (c.a * (1.0 + mip * 0.28) < 0.42) {
		discard;
	}
	ALBEDO = c.rgb * tint * COLOR.rgb * light;
	// Normals describe the whole crown, not the card, so both faces share them.
	NORMAL = FRONT_FACING ? NORMAL : -NORMAL;
	ROUGHNESS = 1.0;
	BACKLIGHT = ALBEDO * vec3(0.55, 0.55, 0.30);
}
