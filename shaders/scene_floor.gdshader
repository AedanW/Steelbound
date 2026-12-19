shader_type spatial;
// Arena floor: the painted ground texture shown as painted (unlit, so it
// matches the backdrop's own ground), fading into the backdrop's ground colour
// with distance. The Compatibility renderer gives unlit surfaces no shadows,
// so fighters get soft painted contact shadows instead (scene_set.gd).
render_mode unshaded, fog_disabled;

uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float tiles_per_m = 0.22;
uniform vec4 haze : source_color = vec4(0.76, 0.44, 0.42, 1.0);
uniform float haze_start = 8.0;
uniform float haze_end = 34.0;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 c = texture(tex, wpos.xz * tiles_per_m).rgb * tint.rgb;
	ALBEDO = mix(c, haze.rgb, smoothstep(haze_start, haze_end, length(VERTEX)));
}
