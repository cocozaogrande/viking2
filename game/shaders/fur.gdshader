shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Shell fur: vertex alpha is the density left at this layer, so strands thin toward the tip.
uniform sampler2D strands : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float scale = 9.0;
uniform float stretch = 0.45;

void fragment() {
	vec2 uv = UV * vec2(scale, scale * stretch);
	uv.x += sin(uv.y * 5.0) * 0.03;
	vec3 s = texture(strands, uv).rgb;
	float keep = 1.0 - COLOR.a;
	if (COLOR.a < 0.01 || (COLOR.a < 0.97 && s.r < keep * 0.95 + 0.04)) {
		discard;
	}
	ALBEDO = COLOR.rgb * COLOR.rgb * (0.9 + 0.8 * s.g);
	ROUGHNESS = 0.62;
	SPECULAR = 0.35;
	BACKLIGHT = COLOR.rgb * 0.12;
}
