shader_type spatial;
render_mode diffuse_burley;

// The ground of the snow, forest and shore arenas. Only the bake tool draws it, the game shows the pictures.
uniform int look = 1;  // 1 snow, 2 autumn forest, 3 black shore
uniform sampler2D mud_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D grass_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D litter : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D splat : repeat_enable, filter_linear_mipmap;

varying vec3 world;
varying vec3 up_;

void vertex() {
	world = VERTEX;
	up_ = NORMAL;
}

void fragment() {
	float r = length(world.xz);
	vec3 s = texture(splat, world.xz * 0.045).rgb;
	vec3 s2 = texture(splat, world.xz * 0.21).rgb;
	vec3 wide = texture(splat, world.xz * 0.0065).rgb;
	float n = s.r * 0.6 + s2.g * 0.4;
	vec3 nrm = normalize(up_);
	float steep = smoothstep(0.90, 0.62, nrm.y + (s.g - 0.5) * 0.2);
	vec2 q = abs(nrm.x) > abs(nrm.z) ? world.zy : world.xy;
	vec2 bump = texture(mud_n, world.xz * 0.24).rg * 2.0 - 1.0;
	float bumpy = 0.5;
	vec3 col;
	if (look == 1) {
		vec3 snow = vec3(0.76, 0.82, 0.92) * (0.90 + 0.16 * s.g);
		// Trampled where they fight, with the ground showing through here and there.
		float ring = 1.0 - smoothstep(9.0, 15.0, r + (n - 0.5) * 8.0);
		col = mix(snow, vec3(0.58, 0.65, 0.77) * (0.80 + 0.35 * s2.g), ring * 0.75);
		col = mix(col, texture(mud_a, world.xz * 0.24).rgb * vec3(0.95, 0.85, 0.80), ring * smoothstep(0.57, 0.66, n) * 0.70);
		bumpy = mix(0.22, 0.75, ring);
		// Old lava breaks through the snow, with rust-red heath around it.
		float lava = s.r * 0.45 + s2.r * 0.20 + wide.r * 0.35 + steep * 0.30 + clamp(world.y, 0.0, 3.0) * 0.035;
		float open_ = smoothstep(14.5, 21.0, r) * (1.0 - smoothstep(190.0, 300.0, r) * 0.5);
		vec3 rock = texture(rock_a, world.xz * 0.12).rgb * vec3(0.30, 0.29, 0.31);
		vec3 heath = mix(vec3(0.20, 0.070, 0.030), vec3(0.26, 0.13, 0.05), s2.b) * (0.6 + 0.8 * s2.g);
		col = mix(col, heath, smoothstep(0.525, 0.555, lava) * open_ * 0.9);
		col = mix(col, rock, smoothstep(0.560, 0.585, lava) * open_);
		bumpy = mix(bumpy, 1.0, smoothstep(0.55, 0.58, lava) * open_);
		// Snow lies in the gullies of the volcano, wind keeps the ribs bare.
		for (int i = 0; i < 3; i++) {
			vec3 cone = i == 0 ? vec3(-196.0, 205.0, 190.0) : (i == 1 ? vec3(-330.0, 70.0, 130.0) : vec3(-80.0, 350.0, 120.0));
			vec2 d = world.xz - cone.xy;
			float k = 1.0 - length(d) / cone.z;
			if (k > 0.08) {
				float a = atan(d.y, d.x);
				float rib = texture(splat, vec2(a * 1.55, length(d) * 0.0022)).r * 0.65 + texture(splat, vec2(a * 4.2, length(d) * 0.006)).g * 0.35;
				float bare = smoothstep(0.475, 0.515, rib + (s.r - 0.5) * 0.22 + 0.05 * sin(a * 11.0)) * smoothstep(0.08, 0.20, k) * (1.0 - smoothstep(0.80, 0.95, k));
				col = mix(mix(col, snow, smoothstep(0.08, 0.2, k)), vec3(0.040, 0.048, 0.075) * (0.7 + 0.8 * s2.g), bare);
			}
		}
	} else if (look == 2) {
		vec3 earth = mix(texture(mud_a, world.xz * 0.24).rgb, texture(mud_a, world.zx * 0.087).rgb, 0.4) * vec3(2.1, 1.65, 1.25);
		vec3 green = texture(grass_a, world.xz * 0.2).rgb * vec3(1.35, 1.55, 0.55);
		vec3 leaves = texture(litter, world.xz * 0.21).rgb;
		vec3 leaves2 = texture(litter, world.zx * 0.13 + 0.37).rgb;
		float edge = smoothstep(7.0, 17.0, r);
		col = mix(earth, green, smoothstep(0.50, 0.58, s.b * 0.6 + s2.b * 0.4 + edge * 0.10 - 0.06) * smoothstep(5.0, 12.0, r));
		float cover = smoothstep(0.40, 0.50, n + edge * 0.17 - 0.13 + (s2.r - 0.5) * 0.25);
		col = mix(col, mix(leaves, leaves2, step(0.5, s2.b)), cover * 0.95);
		bumpy = 0.6;
	} else {
		vec3 stones = texture(rock_a, world.xz * 0.55).rgb * 0.6 + texture(mud_a, world.xz * 0.30).rgb * 0.8;
		col = vec3(dot(stones, vec3(0.33))) * vec3(0.46, 0.48, 0.52) * (0.65 + 0.7 * s.g);
		// Pale shingle where waves have washed the salt up.
		col = mix(col, vec3(0.20, 0.205, 0.21), smoothstep(0.58, 0.68, s2.g * 0.5 + s.r * 0.5) * 0.5);
		col *= mix(0.45, 1.0, smoothstep(-1.6, -0.3, world.y + (n - 0.5)));
		float bare = max(steep, smoothstep(2.0, 12.0, world.y));
		vec3 rk = texture(rock_a, q * vec2(0.030, 0.012)).rgb * 0.6 + texture(rock_a, q * vec2(0.09, 0.03)).rgb * 0.5;
		float seam = texture(splat, vec2((q.x + q.y * 0.35) * 0.012, q.y * 0.0035)).r;
		col = mix(col, vec3(dot(rk, vec3(0.33))) * (0.18 + 0.95 * smoothstep(0.35, 0.65, seam)), bare);
		bump = mix(bump, (texture(rock_n, q * 0.05).rg * 2.0 - 1.0) * 1.4, bare);
		bumpy = 0.9;
	}
	ALBEDO = col;
	ROUGHNESS = 0.92;
	SPECULAR = 0.2;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(nrm + vec3(bump.x, 0.0, bump.y) * bumpy), 0.0)).xyz);
}
