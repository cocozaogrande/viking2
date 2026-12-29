shader_type canvas_item;

// One full-screen pass: speed streaks, wounded desaturation, vignette and flashes.
uniform sampler2D screen : hint_screen_texture, filter_linear;
uniform float speed = 0.0;
uniform float wounded = 0.0;
uniform vec4 flash : source_color = vec4(0.0);
uniform vec2 sun_at = vec2(0.5);
uniform float rays = 0.0;
uniform vec2 centre = vec2(0.5, 0.45);

uniform float warmth = 1.0;
uniform float fade = 0.0;  // the black shore is nearly without colour, except for blood and fire
uniform bool smooth_edges = false;  // stands in for multisampling on slow machines

float luma(vec2 uv) {
	return dot(texture(screen, uv).rgb, vec3(0.3, 0.59, 0.11));
}

vec3 smoothed(vec2 uv, vec2 px) {
	float nw = luma(uv + vec2(-0.5, -0.5) * px);
	float ne = luma(uv + vec2(0.5, -0.5) * px);
	float sw = luma(uv + vec2(-0.5, 0.5) * px);
	float se = luma(uv + vec2(0.5, 0.5) * px);
	float low = min(min(nw, ne), min(sw, se));
	float high = max(max(nw, ne), max(sw, se));
	if (high - low < max(0.035, high * 0.12)) {
		return texture(screen, uv).rgb;
	}
	// Blend along the edge, not across it.
	vec2 way = vec2((sw + se) - (nw + ne), (nw + sw) - (ne + se));
	way = clamp(way / (min(abs(way.x), abs(way.y)) + 0.03), vec2(-6.0), vec2(6.0)) * px;
	vec3 a = 0.5 * (texture(screen, uv - way / 6.0).rgb + texture(screen, uv + way / 6.0).rgb);
	vec3 b = a * 0.5 + 0.25 * (texture(screen, uv - way * 0.5).rgb + texture(screen, uv + way * 0.5).rgb);
	float l = dot(b, vec3(0.3, 0.59, 0.11));
	return l < low || l > high ? a : b;
}

void fragment() {
	vec2 d = SCREEN_UV - centre;
	vec3 c = vec3(0.0);
	if (speed > 0.01) {
		for (int i = 0; i < 6; i++) {
			c += texture(screen, SCREEN_UV - d * speed * 0.022 * float(i)).rgb;
		}
		c /= 6.0;
	} else {
		c = smooth_edges ? smoothed(SCREEN_UV, SCREEN_PIXEL_SIZE) : texture(screen, SCREEN_UV).rgb;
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
	c = mix(c, vec3(g) * vec3(0.98, 1.0, 1.03), fade * (1.0 - smoothstep(0.10, 0.30, c.r - c.b) * smoothstep(0.03, 0.12, c.r - c.g)));
	// Gentle grade: cool shadows, warm lights.
	c = mix(c * vec3(0.94, 1.0, 1.08), c * mix(vec3(1.0), vec3(1.05, 1.0, 0.94), warmth), smoothstep(0.1, 0.7, g));
	float r = length((SCREEN_UV - 0.5) * vec2(1.05, 1.0));
	c *= 1.0 - smoothstep(0.38, 0.86, r) * 0.55;
	c = mix(c, vec3(0.32, 0.02, 0.01), wounded * smoothstep(0.42, 0.85, r) * 0.55);
	c = mix(c, flash.rgb, flash.a);
	COLOR = vec4(c, 1.0);
}
