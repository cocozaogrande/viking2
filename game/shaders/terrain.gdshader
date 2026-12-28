shader_type spatial;
render_mode diffuse_burley;

uniform sampler2D mud_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D grass_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D grass_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D rock_a : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D splat : repeat_enable, filter_linear_mipmap;

varying vec3 world;
varying vec3 up;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up = NORMAL;
}

void fragment() {
	float r = length(world.xz);
	vec3 s = texture(splat, world.xz * 0.045).rgb;
	vec3 s2 = texture(splat, world.xz * 0.21).rgb;
	float n = s.r * 0.6 + s2.g * 0.4;
	// Trampled ring, worn hardest where the fighting is.
	float mud = 1.0 - smoothstep(-1.6, 1.8, r - 12.6 + (n - 0.5) * 9.0);
	mud = max(mud, (1.0 - smoothstep(0.42, 0.52, n)) * (1.0 - smoothstep(18.0, 34.0, r)) * 0.8);
	mud = max(mud, 1.0 - smoothstep(-1.1, -0.2, world.y + (n - 0.5) * 0.8));
	vec3 gm = texture(mud_a, world.xz * 0.24).rgb * (0.75 + 0.5 * s.g);
	vec3 gg = texture(grass_a, world.xz * 0.2).rgb * (0.7 + 0.6 * s.g);
	vec3 col = mix(gg, gm, mud);
	vec3 nm = mix(texture(grass_n, world.xz * 0.2).rgb, texture(mud_n, world.xz * 0.24).rgb, mud);
	// Puddles catch the sky.
	float wet = smoothstep(0.60, 0.72, s2.b * 0.35 + s.b * 0.65) * mud * step(r, 26.0);
	float cliff = smoothstep(0.80, 0.62, up.y + (n - 0.5) * 0.2);
	vec3 rk = texture(rock_a, vec2(world.x + world.z, world.y * 1.4) * 0.045).rgb;
	float snow = smoothstep(34.0, 62.0, world.y + (n - 0.5) * 34.0) * smoothstep(0.45, 0.75, up.y);
	col = mix(col, rk * 0.75, cliff);
	col = mix(col, vec3(0.78, 0.82, 0.88), snow);
	ALBEDO = col * mix(1.0, 0.45, wet);
	ROUGHNESS = mix(mix(0.93, 0.72, mud), 0.08, wet);
	SPECULAR = mix(0.25, 0.6, wet);
	if (r < 60.0) {
		NORMAL_MAP = mix(nm, vec3(0.5, 0.5, 1.0), max(wet, cliff));
		NORMAL_MAP_DEPTH = 1.1;
	}
}
