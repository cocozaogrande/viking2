shader_type spatial;
render_mode unshaded;

// The ground near the ring. Light, torches and shadows are in the textures, so one or two reads are enough.
uniform sampler2D field_near : source_color, repeat_disable, filter_linear_mipmap_anisotropic;  // 34 m wide
uniform sampler2D field_wide : source_color, repeat_disable, filter_linear_mipmap_anisotropic;  // 128 m wide
uniform sampler2D mud_a : source_color, repeat_enable, filter_linear_mipmap;
varying vec2 at;

void vertex() {
	at = VERTEX.xz;
}

void fragment() {
	float edge = max(abs(at.x), abs(at.y));
	vec3 c = edge < 16.9 ? texture(field_near, at / 34.0 + 0.5).rgb : texture(field_wide, at / 128.0 + 0.5).rgb;
	// Grit up close, where the texture runs out of pixels.
	float near = 1.0 - smoothstep(3.0, 11.0, length(VERTEX));
	if (near > 0.0) {
		float grit = dot(texture(mud_a, at * 1.1).rgb, vec3(0.33)) / max(0.004, dot(textureLod(mud_a, at * 1.1, 6.0).rgb, vec3(0.33)));
		c *= mix(1.0, clamp(grit, 0.4, 1.9), near * 0.55);
	}
	ALBEDO = mix(vec3(dot(c, vec3(0.3, 0.59, 0.11))), c, 0.72) * 2.4;
}
