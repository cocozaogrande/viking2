shader_type spatial;
render_mode specular_schlick_ggx;

uniform sampler2D waves : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D splat : repeat_enable, filter_linear_mipmap;
uniform float rough_sea = 0.0;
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
	if (rough_sea > 0.0) {
		// Broken crests that wander with the swell, and surf running up the shore.
		float swell = 0.5 + 0.5 * sin(dot(world.xz, vec2(0.32, 0.21)) - TIME * 0.9 + 2.0 * texture(splat, world.xz * 0.02).r);
		float crest = texture(splat, world.xz * vec2(0.045, 0.10) + TIME * vec2(0.012, 0.02)).r * texture(splat, world.xz * 0.17 - TIME * 0.02).g;
		float r = length(world.xz) + 5.0 * (texture(splat, world.xz * 0.03).b - 0.5);
		float surf = smoothstep(0.55, 1.0, sin(r * 0.95 + TIME * 0.8)) * smoothstep(36.0, 26.0, r);
		float foam = smoothstep(0.30, 0.42, crest * (0.75 + 0.5 * swell) + surf * 0.16) * 0.8;
		ALBEDO = mix(mix(vec3(0.030, 0.034, 0.038), vec3(0.12, 0.125, 0.13), f), vec3(0.62, 0.64, 0.66), foam);
		ROUGHNESS = mix(0.22, 0.9, foam);
		NORMAL_MAP_DEPTH = 1.1;
	}
}
