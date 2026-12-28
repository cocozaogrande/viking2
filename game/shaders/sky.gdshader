shader_type sky;
render_mode use_quarter_res_pass;

uniform sampler2D noise : repeat_enable, filter_linear_mipmap;
uniform vec3 sun_dir = vec3(0.8, 0.2, -0.5);

float layer(vec2 uv) {
	return texture(noise, uv).r * 0.55 + texture(noise, uv * 2.7 + 0.3).g * 0.3 + texture(noise, uv * 6.1 + 0.7).b * 0.15;
}

void sky() {
	vec3 d = EYEDIR;
	float sun = max(dot(d, normalize(sun_dir)), 0.0);
	float h = clamp(d.y, 0.0, 1.0);
	vec3 low = mix(vec3(0.33, 0.39, 0.47), vec3(1.0, 0.50, 0.22), pow(sun, 3.0) * 0.9);
	vec3 high = vec3(0.085, 0.135, 0.22);
	vec3 col = mix(low, high, pow(h, 0.45));
	col += vec3(1.0, 0.55, 0.25) * pow(sun, 24.0) * 0.5 * (1.0 - h);
	if (d.y > 0.0) {
		vec2 p = d.xz / (d.y + 0.16);
		float c = layer(p * 0.11 + 0.17);
		float c2 = layer(p * 0.11 + 0.17 + sun_dir.xz * 0.018);
		float cover = smoothstep(0.46, 0.68, c) * smoothstep(0.0, 0.14, d.y);
		float lit = clamp((c - c2) * 5.0 + 0.45, 0.0, 1.0);
		vec3 dark = vec3(0.13, 0.155, 0.2);
		vec3 bright = mix(vec3(0.42, 0.45, 0.5), vec3(1.15, 0.62, 0.34), pow(sun, 1.6));
		col = mix(col, mix(dark, bright, lit * 0.75), cover * 0.92);
	}
	COLOR = col;
}
