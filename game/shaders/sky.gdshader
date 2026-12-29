shader_type sky;

// Low sun over the fjord. Warmth gathers around the sun, the opposite horizon keeps a dusky pink band.
uniform sampler2D noise : repeat_enable, filter_linear_mipmap;
uniform bool painted = false;
uniform sampler2D west : source_color, repeat_disable, filter_linear;
uniform sampler2D east : source_color, repeat_disable, filter_linear;
uniform vec3 sun_dir = vec3(0.8, 0.2, -0.5);

float cloud(vec2 uv) {
	return texture(noise, uv).r * 0.62 + texture(noise, uv * 2.3 + 0.31).r * 0.25 + texture(noise, uv * 5.3 + 0.7).g * 0.13;
}

void sky() {
	vec3 d = EYEDIR;
	if (painted && !AT_CUBEMAP_PASS) {
		// The backdrop: rows are packed toward the horizon, each half has a margin of 4 of its 4096 columns. See tools/assets/pack_bake.py.
		float turn = atan(d.x, d.z) / TAU + 0.5;
		float row = 1.0 - pow(clamp((degrees(asin(clamp(d.y, -1.0, 1.0))) + 8.0) / 98.0, 0.0, 1.0), 0.7);
		float column = (fract(turn * 2.0) * 4088.0 + 4.0) / 4096.0;
		COLOR = 2.0 * (turn < 0.5 ? textureLod(west, vec2(column, row), 0.0) : textureLod(east, vec2(column, row), 0.0)).rgb;
	} else {
	vec3 l = normalize(sun_dir);
	float mu = dot(d, l);
	float sun = max(mu, 0.0);
	float h = clamp(d.y, 0.0, 1.0);
	vec3 zenith = mix(vec3(0.165, 0.225, 0.31), vec3(0.25, 0.26, 0.31), sun * 0.6);
	vec3 cool = mix(vec3(0.36, 0.36, 0.44), vec3(0.42, 0.33, 0.35), smoothstep(0.03, 0.16, h) * (1.0 - smoothstep(0.16, 0.40, h)));
	vec3 warm = vec3(1.02, 0.56, 0.27);
	vec3 low = mix(cool, warm, pow(0.5 + 0.5 * mu, 3.2));
	vec3 col = mix(low, zenith, 1.0 - exp(-h * 3.4));
	col += vec3(1.0, 0.50, 0.20) * pow(sun, 10.0) * 0.18;
	col += vec3(1.0, 0.68, 0.36) * pow(sun, 160.0) * 0.8;
	if (d.y > 0.0) {
		vec2 p = d.xz / (d.y + 0.42);
		// Long banks drawn out across the wind, and a thin veil high above.
		vec2 q = vec2(dot(p, vec2(0.83, 0.55)) * 0.095, dot(p, vec2(-0.55, 0.83)) * 0.165) + 0.17;  // still: moving clouds would redraw the sky light every frame
		float c = cloud(q);
		float toward = cloud(q + vec2(dot(l.xz, vec2(0.83, 0.55)) * 0.012, dot(l.xz, vec2(-0.55, 0.83)) * 0.028));
		float seen = smoothstep(0.015, 0.16, d.y);
		float cover = smoothstep(0.42, 0.82, c) * seen;
		float thick = smoothstep(0.52, 0.95, c);
		float lit = clamp((c - toward) * 4.0 + 0.55, 0.0, 1.0);
		vec3 shade = mix(vec3(0.24, 0.27, 0.36), vec3(0.42, 0.29, 0.28), sun);
		vec3 glow = mix(vec3(0.72, 0.60, 0.58), vec3(1.35, 0.78, 0.42), pow(0.5 + 0.5 * mu, 2.0));
		vec3 body = mix(glow, shade, thick * 0.75 * (1.0 - lit * 0.55));
		col = mix(col, body, cover * 0.62);
		float veil = smoothstep(0.45, 0.9, texture(noise, q * vec2(0.8, 1.9) + 0.5).r) * seen;
		col = mix(col, glow, veil * 0.14);
	}
	COLOR = col;
	}
}
