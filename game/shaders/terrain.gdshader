shader_type spatial;
render_mode diffuse_burley;

uniform sampler2D mud_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D grass_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D grass_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D rock_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D splat : repeat_enable, filter_linear_mipmap;
uniform sampler2D land_n : hint_default_white, repeat_disable, filter_linear_mipmap;

varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float r = length(world.xz);
	vec3 s = texture(splat, world.xz * 0.045).rgb;
	vec3 s2 = texture(splat, world.xz * 0.21).rgb;
	vec3 wide = texture(splat, world.xz * 0.0065).rgb;
	float n = s.r * 0.6 + s2.g * 0.4;
	vec3 land = texture(land_n, world.xz / 880.0 + 0.5).rgb;
	vec2 tilt = (land.rg * 2.0 - 1.0) * smoothstep(18.0, 40.0, r);
	vec3 nrm = normalize(vec3(tilt.x, sqrt(max(0.02, 1.0 - dot(tilt, tilt))), tilt.y));
	float open_sky = mix(1.0, land.b, smoothstep(20.0, 60.0, r));

	// Trampled ring, worn hardest where the fighting is.
	float mud = 1.0 - smoothstep(-1.6, 1.8, r - 12.6 + (n - 0.5) * 9.0);
	mud = max(mud, (1.0 - smoothstep(0.42, 0.52, n)) * (1.0 - smoothstep(18.0, 34.0, r)) * 0.8);
	mud = max(mud, 1.0 - smoothstep(-1.1, -0.2, world.y + (n - 0.5) * 0.8));
	vec2 detail;
	vec3 col;
	float rough;
	float wet = 0.0;
	if (r < 90.0) {
		// Two scales of the same earth hide the repeat.
		vec3 gm = mix(texture(mud_a, world.xz * 0.24).rgb, texture(mud_a, world.zx * 0.087 + 0.3).rgb, 0.45) * (0.62 + 0.85 * s.g);
		vec3 gg = texture(grass_a, world.xz * 0.2).rgb * (0.55 + 0.75 * s.g);
		col = mix(gg, gm, mud);
		detail = mix(texture(grass_n, world.xz * 0.2).rg, texture(mud_n, world.xz * 0.24).rg, mud) * 2.0 - 1.0;
		wet = smoothstep(0.64, 0.74, s2.b * 0.3 + s.b * 0.7) * mud * step(r, 26.0);
		rough = mix(0.96, 0.88, mud);
	} else {
		col = texture(grass_a, world.xz * 0.03).rgb;
		detail = vec2(0.0);
		rough = 0.95;
	}
	// Farther up: dark forest floor, then heath, scree and bare rock, then snow on whatever is not too steep.
	float up = world.y + (wide.g - 0.5) * 36.0 + (s.r - 0.5) * 10.0;
	vec3 heath = mix(vec3(0.050, 0.058, 0.024), vec3(0.115, 0.085, 0.045), smoothstep(0.35, 0.65, wide.b)) * (0.6 + 0.8 * s.g);
	col = mix(col, heath, smoothstep(45.0, 95.0, r));
	float steep = smoothstep(0.86, 0.66, nrm.y + (s.g - 0.5) * 0.22);
	float bare = max(steep, smoothstep(58.0, 96.0, up)) * smoothstep(22.0, 40.0, r);
	if (bare > 0.01) {
		vec2 q = abs(nrm.x) > abs(nrm.z) ? world.zy : world.xy;
		vec3 rk = texture(rock_a, q * vec2(0.022, 0.034)).rgb * 0.6 + texture(rock_a, q * 0.11).rgb * 0.5;
		vec3 scree = texture(rock_a, world.xz * 0.06).rgb * 0.38;
		col = mix(col, mix(scree * 0.75, rk * vec3(0.36, 0.36, 0.39) * (0.35 + 1.3 * wide.r) * (0.6 + 0.8 * s.g), steep), bare);
		detail = mix(detail, (texture(rock_n, q * 0.05).rg * 2.0 - 1.0) * 1.2, steep);
		rough = mix(rough, 0.85, bare);
	}
	float snow = smoothstep(128.0, 196.0, up + (0.8 - land.b) * 45.0) * smoothstep(0.70, 0.90, nrm.y + (s2.r - 0.5) * 0.16);
	snow = max(snow, smoothstep(195.0, 245.0, up) * smoothstep(0.58, 0.82, nrm.y + (s.r - 0.5) * 0.3));
	col = mix(col, vec3(0.56, 0.61, 0.68), snow);
	nrm = normalize(nrm + vec3(detail.x, 0.0, detail.y) * mix(0.75, 0.1, max(wet, snow)));

	ALBEDO = col * mix(1.0, 0.45, wet) * mix(0.45, 1.0, open_sky);
	ROUGHNESS = mix(rough, 0.10, wet);
	SPECULAR = mix(0.22, 0.55, wet);
	AO = open_sky;
	NORMAL = normalize((VIEW_MATRIX * vec4(nrm, 0.0)).xyz);
}
