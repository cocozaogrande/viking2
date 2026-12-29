shader_type spatial;
render_mode cull_back, specular_disabled;

// Drawn look: flat colour, one crisp shadow edge, a rim of light.
// The alpha of the vertex colour is the material: 1 cloth, 0.7 skin, 0.4 metal, 0.1 eyes and drawn lines.
uniform sampler2D paint : source_color, hint_default_white, filter_linear_mipmap;
uniform vec4 glow : source_color = vec4(0.0);
uniform sampler2D noise : hint_default_white, repeat_enable, filter_linear_mipmap;
varying flat float kind;
varying float fold;   // how the cloth turns toward or away from the light
varying float hatch;  // 1 between the drawn lines, 0 on them

void vertex() {
	kind = COLOR.a;
}

void fragment() {
	vec3 c = pow(COLOR.rgb, vec3(2.2)) * texture(paint, UV).rgb;
	c = mix(vec3(dot(c, vec3(0.3, 0.59, 0.11))), c, 0.78);
	// UV holds the place in the rest pose (zero on gear). Long folds hang down, pen lines cross them.
	bool worn = UV.y != 0.0;
	vec3 grain = texture(noise, UV * vec2(1.7, 0.42)).rgb;
	fold = worn && kind > 0.85 ? (grain.r - 0.5) * (kind > 0.95 ? 1.5 : 0.5) : 0.0;
	float line = (UV.y + UV.x * 0.75) * 85.0 + grain.g * 2.5;
	float fine = fwidth(line);
	hatch = worn && kind > 0.85 ? mix(smoothstep(0.24, 0.24 + max(fine, 0.12), abs(fract(line) - 0.5) * 2.0), 1.0, smoothstep(0.22, 0.42, fine)) : 1.0;
	if (kind > 0.95 && worn) {
		c *= 0.86 + 0.28 * texture(noise, UV * vec2(3.1, 2.7)).g;
	}
	bool skin = kind > 0.55 && kind < 0.85;
	bool metal = kind > 0.25 && kind < 0.55;
	ALBEDO = c;
	ROUGHNESS = metal ? 0.3 : 1.0;
	METALLIC = 0.0;
	float edge = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = smoothstep(0.62, 0.72, edge) * smoothstep(-0.2, 0.6, (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y);
	EMISSION = c * (skin ? vec3(0.08, 0.05, 0.05) : vec3(0.05)) + (c + 0.04) * rim * 0.45 + glow.rgb * glow.a * smoothstep(0.35, 0.9, edge);
	if (kind < 0.25) {
		EMISSION = c * 0.55;
	}
}

void light() {
	float lit = dot(NORMAL, LIGHT) + fold;
	if (LIGHT_IS_DIRECTIONAL) {
		float step_ = smoothstep(0.02, 0.10, lit);
		vec3 shade = kind > 0.55 && kind < 0.85 ? vec3(0.72, 0.61, 0.62) : vec3(0.60, 0.60, 0.70);
		vec3 k = mix(shade, vec3(1.0), step_);
		// Pen hatching where the light fails.
		k *= mix(1.0, mix(0.62, 1.0, hatch), smoothstep(0.02, -0.12, lit) * smoothstep(-0.75, -0.25, lit));
		if (kind > 0.25 && kind < 0.55) {
			float spark = smoothstep(0.90, 0.94, dot(normalize(LIGHT + VIEW), NORMAL));
			k += vec3(1.4) * spark * step_;
		}
		if (kind < 0.25) {
			k = mix(vec3(0.55), vec3(0.8), step_);
		}
		DIFFUSE_LIGHT += k * LIGHT_COLOR / PI * (kind > 0.55 && kind < 0.85 ? 0.44 : 1.08);
	} else {
		DIFFUSE_LIGHT += smoothstep(0.0, 0.15, lit) * ATTENUATION * LIGHT_COLOR / PI;
	}
}
