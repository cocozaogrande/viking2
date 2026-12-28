shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D noise : repeat_enable, filter_linear_mipmap;
uniform float seed = 0.0;

void vertex() {
	// Turns toward the camera around the vertical axis only.
	vec3 pos = MODEL_MATRIX[3].xyz;
	vec3 to = CAMERA_POSITION_WORLD - pos;
	to.y = 0.0;
	vec3 z = normalize(to);
	vec3 x = normalize(cross(vec3(0.0, 1.0, 0.0), z));
	float s = length(MODEL_MATRIX[1].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(x * s, 0.0), vec4(0.0, s, 0.0, 0.0), vec4(z * s, 0.0), vec4(pos, 1.0));
}

void fragment() {
	vec2 uv = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y);
	float t = TIME * 1.1 + seed;
	float n = texture(noise, vec2(UV.x * 0.28 + seed, uv.y * 0.22 - t * 0.55)).r * 0.65 + texture(noise, vec2(UV.x * 0.6 - seed, uv.y * 0.45 - t * 0.95)).g * 0.35;
	float x = uv.x + (n - 0.5) * 0.9 * uv.y;
	float body = 1.0 - smoothstep(0.0, 1.0, abs(x) / (0.62 * pow(max(1.0 - uv.y, 0.0), 0.65) * smoothstep(-0.05, 0.22, uv.y) + 0.001));
	float heat = clamp(body * (1.35 - uv.y * 0.8) * (0.45 + n * 1.1), 0.0, 1.0);
	vec3 col = mix(vec3(0.7, 0.09, 0.01), vec3(1.0, 0.45, 0.08), smoothstep(0.15, 0.55, heat));
	col = mix(col, vec3(1.0, 0.86, 0.5), smoothstep(0.5, 0.95, heat));
	ALBEDO = col * heat * 2.2;
	ALPHA = heat;
}
