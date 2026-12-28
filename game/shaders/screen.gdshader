shader_type canvas_item;

// One full-screen pass: speed streaks, wounded desaturation, vignette and flashes.
uniform sampler2D screen : hint_screen_texture, filter_linear;
uniform float speed = 0.0;
uniform float wounded = 0.0;
uniform vec4 flash : source_color = vec4(0.0);
uniform vec2 centre = vec2(0.5, 0.45);

void fragment() {
	vec2 d = SCREEN_UV - centre;
	vec3 c = vec3(0.0);
	if (speed > 0.01) {
		for (int i = 0; i < 6; i++) {
			c += texture(screen, SCREEN_UV - d * speed * 0.022 * float(i)).rgb;
		}
		c /= 6.0;
	} else {
		c = texture(screen, SCREEN_UV).rgb;
	}
	float g = dot(c, vec3(0.3, 0.59, 0.11));
	c = mix(c, vec3(g), wounded * 0.2);
	// Gentle grade: cool shadows, warm lights.
	c = mix(c * vec3(0.94, 1.0, 1.08), c * vec3(1.05, 1.0, 0.94), smoothstep(0.1, 0.7, g));
	float r = length((SCREEN_UV - 0.5) * vec2(1.05, 1.0));
	c *= 1.0 - smoothstep(0.38, 0.86, r) * 0.55;
	c = mix(c, vec3(0.32, 0.02, 0.01), wounded * smoothstep(0.42, 0.85, r) * 0.55);
	c = mix(c, flash.rgb, flash.a);
	COLOR = vec4(c, 1.0);
}
