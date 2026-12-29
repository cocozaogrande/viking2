shader_type spatial;
render_mode cull_back, specular_disabled;

// Drawn look: flat colour, one crisp shadow edge, a rim of light.
// The alpha of the vertex colour is the material: 1 cloth, 0.7 skin, 0.4 metal, 0.1 eyes and drawn lines.
uniform sampler2D paint : source_color, hint_default_white, filter_linear_mipmap;
uniform vec4 glow : source_color = vec4(0.0);
varying flat float kind;

void vertex() {
	kind = COLOR.a;
}

void fragment() {
	vec3 c = pow(COLOR.rgb, vec3(2.2)) * texture(paint, UV).rgb;
	bool skin = kind > 0.55 && kind < 0.85;
	bool metal = kind > 0.25 && kind < 0.55;
	ALBEDO = c;
	ROUGHNESS = metal ? 0.3 : 1.0;
	METALLIC = 0.0;
	float edge = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = smoothstep(0.62, 0.72, edge) * smoothstep(-0.2, 0.6, (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y);
	EMISSION = c * (skin ? vec3(0.10, 0.05, 0.05) : vec3(0.02)) + (c + 0.04) * rim * 0.45 + glow.rgb * glow.a * smoothstep(0.35, 0.9, edge);
	if (kind < 0.25) {
		EMISSION = c * 0.55;
	}
}

void light() {
	float lit = dot(NORMAL, LIGHT);
	if (LIGHT_IS_DIRECTIONAL) {
		float step_ = smoothstep(0.02, 0.10, lit) * smoothstep(0.25, 0.55, ATTENUATION);
		vec3 shade = kind > 0.55 && kind < 0.85 ? vec3(0.74, 0.58, 0.60) : vec3(0.46, 0.46, 0.56);
		vec3 k = mix(shade, vec3(1.0), step_);
		if (kind > 0.25 && kind < 0.55) {
			float spark = smoothstep(0.90, 0.94, dot(normalize(LIGHT + VIEW), NORMAL));
			k += vec3(1.4) * spark * step_;
		}
		if (kind < 0.25) {
			k = mix(vec3(0.55), vec3(0.8), step_);
		}
		DIFFUSE_LIGHT += k * LIGHT_COLOR / PI * (kind > 0.55 && kind < 0.85 ? 0.36 : 0.54);
	} else {
		DIFFUSE_LIGHT += smoothstep(0.0, 0.15, lit) * ATTENUATION * LIGHT_COLOR / PI;
	}
}
