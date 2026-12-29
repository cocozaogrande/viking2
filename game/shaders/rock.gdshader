shader_type spatial;
render_mode diffuse_burley;

// Stone projected from three sides, with moss on top and damp earth at the foot.
uniform sampler2D rock_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D splat : repeat_enable, filter_linear_mipmap;

uniform vec3 cap = vec3(0.085, 0.10, 0.032);  // what lies on top: moss, snow
uniform float cap_low = 0.50;
uniform vec3 foot = vec3(0.075, 0.052, 0.034);
uniform float bright = 1.0;

varying vec3 world;
varying vec3 side;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	side = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec3 n = normalize(side);
	vec3 w = pow(abs(n), vec3(5.0));
	w /= w.x + w.y + w.z;
	vec3 p = world * 0.36;
	vec3 a = texture(rock_a, p.zy).rgb * w.x + texture(rock_a, p.xz).rgb * w.y + texture(rock_a, p.xy).rgb * w.z;
	vec2 nx = texture(rock_n, p.zy).rg * 2.0 - 1.0;
	vec2 ny = texture(rock_n, p.xz).rg * 2.0 - 1.0;
	vec2 nz = texture(rock_n, p.xy).rg * 2.0 - 1.0;
	vec3 bump = vec3(0.0, nx.y, nx.x) * w.x + vec3(ny.x, 0.0, ny.y) * w.y + vec3(nz.x, nz.y, 0.0) * w.z;
	n = normalize(n + bump * 0.9);
	vec3 s = texture(splat, world.xz * 0.16 + world.y * 0.07).rgb;
	float moss = smoothstep(cap_low, cap_low + 0.28, n.y * 0.62 + s.r * 0.5) * max(smoothstep(0.35, 0.6, s.g), step(cap_low, 0.3));
	float earth = 1.0 - smoothstep(0.0, 0.42, world.y + (s.b - 0.5) * 0.35);
	vec3 col = mix(vec3(dot(a, vec3(0.33))), a, 0.6) * (0.55 + 0.6 * s.g) * vec3(0.98, 1.0, 1.02) * bright;
	col = mix(col, cap * mix(0.6 + s.b, 1.0, step(cap_low, 0.3)), moss * 0.92);
	col = mix(col, foot, earth * 0.75 * step(world.y, 1.0));
	ALBEDO = col * COLOR.rgb;
	ROUGHNESS = mix(0.80, 0.97, moss) - 0.15 * s.b;
	SPECULAR = 0.3;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
