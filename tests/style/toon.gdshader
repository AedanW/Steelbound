shader_type spatial;
// Test toon shader: hard two-tone light, shadow colour comes from the scene's
// ambient light, a fresnel rim on the lit side, and optional emission.
render_mode diffuse_lambert, specular_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool use_tex = true;
uniform vec4 albedo : source_color = vec4(1.0);
uniform float blur_lod = 3.5;       // sample a blurry mip so painted wear reads as flat colour
uniform float saturate_by = 1.25;
uniform float delight = 0.0;        // 0-1: lift painted dark shapes toward the area's average colour
uniform float delight_lod = 5.0;
uniform bool use_vcol = true;
uniform float color_gain = 1.35;
uniform float shade_amount = 1.0;   // 1 = full two-tone toon; lower lets painted texture shading lead
uniform float threshold = 0.25;     // how much of the form falls into shadow
uniform float softness = 0.02;
uniform vec4 rim_color : source_color = vec4(1.0, 0.9, 0.7, 1.0);
uniform float rim_strength = 0.9;
uniform float rim_width = 0.6;
uniform vec4 emission_color : source_color = vec4(0.0);
uniform float emission_energy = 0.0;

void fragment() {
	vec3 c = albedo.rgb;
	if (use_vcol) { c *= COLOR.rgb * color_gain; }
	if (use_tex) {
		vec3 t = textureLod(albedo_tex, UV, blur_lod).rgb;
		if (delight > 0.0) {
			vec3 avg = textureLod(albedo_tex, UV, delight_lod).rgb;
			float lt = dot(t, vec3(0.299, 0.587, 0.114));
			float la = dot(avg, vec3(0.299, 0.587, 0.114));
			// how much darker this texel is than its surroundings
			float dark = clamp((la - lt) / max(la, 0.02), 0.0, 1.0);
			t = mix(t, avg * 1.15, smoothstep(0.15, 0.6, dark) * delight);
		}
		float l = dot(t, vec3(0.299, 0.587, 0.114));
		c *= clamp(mix(vec3(l), t, saturate_by), 0.0, 1.0);
	}
	ALBEDO = c;
	EMISSION = emission_color.rgb * emission_energy;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float lit = smoothstep(threshold - softness, threshold + softness, ndl) * ATTENUATION;
	DIFFUSE_LIGHT += LIGHT_COLOR * mix(1.0, lit, shade_amount) * ALBEDO;
	// rim: edges of the form that face the light, seen from the camera
	float fres = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float edge = smoothstep(rim_width, rim_width + 0.05, fres);
	float side = smoothstep(-0.2, 0.1, ndl);
	DIFFUSE_LIGHT += rim_color.rgb * edge * side * rim_strength * ATTENUATION;
}
