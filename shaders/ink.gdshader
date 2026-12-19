shader_type spatial;
// Graphic-novel look for hand-painted models (the Tripo orc): keeps the painted
// texture sharp, splits the form with one hard shadow edge in a tinted colour
// (never black) and adds a warm rim from behind. It uses its own key and rim
// directions (world space) instead of the arena sun, so the painted side faces
// the camera. An optional glow mask (R eyes, G bone, B cloth) lights parts from
// within: they skip the shadow, brighten and pulse. Numbers: arena.json "ink_look".
// delight > 0 (the "Toon" look, arena.json "toon_look") lifts the shadows drawn
// into the texture toward each area's average colour, so this shader's own
// shadow edge does the shading instead.
render_mode unshaded, cull_back;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool use_tex = true;
uniform bool use_vcol = false;
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec3 key_dir = vec3(-0.6, 0.7, 0.45);
uniform vec3 rim_dir = vec3(0.7, 0.35, -0.6);
uniform vec4 shadow_tint : source_color = vec4(0.55, 0.52, 0.72, 1.0);
uniform float lit_gain = 1.05;
uniform vec4 light_color : source_color = vec4(1.0);  // the key light's colour: tints the lit side (and everything in the Painted look)
uniform float threshold = 0.05;     // higher = more of the form in shadow
uniform float softness = 0.012;
uniform vec4 rim_color : source_color = vec4(1.0, 0.82, 0.55, 1.0);
uniform float rim_strength = 0.6;
uniform float rim_width = 0.6;

uniform float delight = 0.0;        // 0-1: lift shadows drawn into the texture
uniform float delight_lod = 5.0;    // mip level used as the area's average colour

uniform bool use_glow = false;
uniform sampler2D glow_mask : hint_default_black, filter_linear;
uniform vec4 eye_color : source_color = vec4(1.0, 0.7, 0.15, 1.0);
uniform float eye_strength = 2.5;
uniform vec4 bone_color : source_color = vec4(1.0, 0.92, 0.7, 1.0);
uniform float bone_strength = 0.8;
uniform vec4 cloth_color : source_color = vec4(1.0, 0.18, 0.08, 1.0);
uniform float cloth_strength = 0.6;
uniform float glow_edge = 0.8;      // extra glow where the part turns away from the camera
uniform float pulse_speed = 2.2;
uniform float pulse_depth = 0.25;

void fragment() {
	vec3 c = albedo.rgb;
	if (use_tex) {
		vec3 t = texture(albedo_tex, UV).rgb;
		if (delight > 0.0) {
			vec3 avg = textureLod(albedo_tex, UV, delight_lod).rgb;
			float lt = dot(t, vec3(0.299, 0.587, 0.114));
			float la = dot(avg, vec3(0.299, 0.587, 0.114));
			float dark = clamp((la - lt) / max(la, 0.02), 0.0, 1.0);  // darker than its surroundings
			t = mix(t, avg * 1.15, smoothstep(0.15, 0.6, dark) * delight);
		}
		c *= t;
	}
	if (use_vcol) { c *= COLOR.rgb; }
	vec3 n = NORMAL;  // view space
	vec3 k = normalize((VIEW_MATRIX * vec4(normalize(key_dir), 0.0)).xyz);
	vec3 r = normalize((VIEW_MATRIX * vec4(normalize(rim_dir), 0.0)).xyz);
	float lit = smoothstep(threshold - softness, threshold + softness, dot(n, k));
	vec3 col = c * mix(shadow_tint.rgb, light_color.rgb * lit_gain, lit);
	float fres = 1.0 - clamp(dot(n, VIEW), 0.0, 1.0);
	float edge = smoothstep(rim_width, rim_width + 0.04, fres) * smoothstep(-0.05, 0.2, dot(n, r));
	col += rim_color.rgb * edge * rim_strength;
	if (use_glow) {
		vec3 m = texture(glow_mask, UV).rgb;
		float any_glow = clamp(m.r + m.g + m.b, 0.0, 1.0);
		col = mix(col, c * light_color.rgb * lit_gain, any_glow);  // glowing parts ignore the shadow
		float pulse = 1.0 - pulse_depth * (0.5 + 0.5 * sin(TIME * pulse_speed));
		float halo = 1.0 + glow_edge * fres;
		col += (eye_color.rgb * m.r * eye_strength
			+ bone_color.rgb * m.g * bone_strength
			+ cloth_color.rgb * m.b * cloth_strength) * pulse * halo;
	}
	ALBEDO = col;
}
