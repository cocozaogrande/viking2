shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;

uniform sampler2D tex : source_color, filter_linear_mipmap;
uniform float sway = 0.12;
uniform vec3 tint : source_color = vec3(1.0);
uniform float up_light = 0.0;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float k = VERTEX.y * VERTEX.y * sway;
	VERTEX.x += sin(TIME * 1.7 + w.x * 0.5 + w.z * 0.31) * k;
	VERTEX.z += sin(TIME * 1.3 + w.z * 0.6) * k * 0.6;
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), up_light));
}

void fragment() {
	vec4 c = texture(tex, UV);
	if (c.a < 0.42) {
		discard;
	}
	ALBEDO = c.rgb * tint * COLOR.rgb;
	ROUGHNESS = 1.0;
	BACKLIGHT = c.rgb * 0.35;
}
