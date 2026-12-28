shader_type canvas_item;

// One full-screen pass: speed streaks, wounded desaturation, vignette and flashes.
uniform sampler2D screen : hint_screen_texture, filter_linear;
uniform float speed = 0.0;
uniform float wounded = 0.0;
uniform vec4 flash : source_color = vec4(0.0);
uniform vec2 sun_at = vec2(0.5);
uniform float rays = 0.0;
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
	if (rays > 0.01) {
		// Light bleeding past ridges, trees and fighters, toward the viewer.
		vec2 way = (sun_at - SCREEN_UV) / 14.0;
		float jitter = fract(sin(dot(FRAGCOORD.xy, vec2(12.99, 78.23))) * 43758.5);
		vec3 beam = vec3(0.0);
		for (int i = 0; i < 10; i++) {
			vec3 t = texture(screen, SCREEN_UV + way * (float(i) + jitter)).rgb;
			beam += max(t - 0.62, 0.0) * (1.0 - float(i) * 0.05);
		}
		c += beam * vec3(1.0, 0.72, 0.45) * 0.045 * rays * (1.0 - smoothstep(0.0, 1.1, distance(sun_at, SCREEN_UV)));
	}
	float g = dot(c, vec3(0.3, 0.59, 0.11));
	c = mix(c, vec3(g), wounded * 0.2);
	c = mix(vec3(g), c, 0.86);
	// Gentle grade: cool shadows, warm lights.
	c = mix(c * vec3(0.94, 1.0, 1.08), c * vec3(1.05, 1.0, 0.94), smoothstep(0.1, 0.7, g));
	float r = length((SCREEN_UV - 0.5) * vec2(1.05, 1.0));
	c *= 1.0 - smoothstep(0.38, 0.86, r) * 0.55;
	c = mix(c, vec3(0.32, 0.02, 0.01), wounded * smoothstep(0.42, 0.85, r) * 0.55);
	c = mix(c, flash.rgb, flash.a);
	COLOR = vec4(c, 1.0);
}
