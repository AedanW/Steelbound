shader_type spatial;
// Graphic-novel look for hand-painted models (the Tripo orc): keeps the painted
// texture sharp, splits the form with one hard shadow edge in a tinted colour
// (never black) and adds a warm rim from behind. It uses its own key and rim
// directions (world space) instead of the arena sun, so the painted side faces
// the camera. Numbers come from arena.json "ink_look".
render_mode unshaded, cull_back;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool use_tex = true;
uniform bool use_vcol = false;
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec3 key_dir = vec3(-0.6, 0.7, 0.45);
uniform vec3 rim_dir = vec3(0.7, 0.35, -0.6);
uniform vec4 shadow_tint : source_color = vec4(0.55, 0.52, 0.72, 1.0);
uniform float lit_gain = 1.05;
uniform float threshold = 0.05;     // higher = more of the form in shadow
uniform float softness = 0.012;
uniform vec4 rim_color : source_color = vec4(1.0, 0.82, 0.55, 1.0);
uniform float rim_strength = 0.6;
uniform float rim_width = 0.6;

void fragment() {
	vec3 c = albedo.rgb;
	if (use_tex) { c *= texture(albedo_tex, UV).rgb; }
	if (use_vcol) { c *= COLOR.rgb; }
	vec3 n = NORMAL;  // view space
	vec3 k = normalize((VIEW_MATRIX * vec4(normalize(key_dir), 0.0)).xyz);
	vec3 r = normalize((VIEW_MATRIX * vec4(normalize(rim_dir), 0.0)).xyz);
	float lit = smoothstep(threshold - softness, threshold + softness, dot(n, k));
	vec3 col = c * mix(shadow_tint.rgb, vec3(lit_gain), lit);
	float fres = 1.0 - clamp(dot(n, VIEW), 0.0, 1.0);
	float edge = smoothstep(rim_width, rim_width + 0.04, fres) * smoothstep(-0.05, 0.2, dot(n, r));
	col += rim_color.rgb * edge * rim_strength;
	ALBEDO = col;
}
