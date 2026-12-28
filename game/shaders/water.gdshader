shader_type spatial;
render_mode specular_schlick_ggx;

uniform sampler2D waves : hint_normal, repeat_enable, filter_linear_mipmap;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world.xz * 0.05;
	vec3 a = texture(waves, p + TIME * vec2(0.008, 0.004)).rgb;
	vec3 b = texture(waves, p * 2.7 - TIME * vec2(0.012, -0.009)).rgb;
	NORMAL_MAP = mix(a, b, 0.5);
	NORMAL_MAP_DEPTH = 0.55;
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALBEDO = mix(vec3(0.016, 0.042, 0.055), vec3(0.09, 0.14, 0.17), f);
	ROUGHNESS = 0.12;
	SPECULAR = 0.7;
}
