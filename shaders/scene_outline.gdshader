shader_type spatial;
// Ink outline for scenery: the same constant-width inverted hull as
// ink_outline.gdshader, but it fades into the scene's distance haze with the
// prop it outlines, so far props don't keep hard black edges.
render_mode unshaded, cull_front, shadows_disabled;

uniform vec4 ink : source_color = vec4(0.04, 0.03, 0.05, 1.0);
uniform float width_px = 2.2;
uniform vec4 haze : source_color = vec4(0.78, 0.47, 0.45, 1.0);
uniform float haze_start = 8.0;
uniform float haze_end = 30.0;

void vertex() {
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec3 n = normalize(mat3(MODELVIEW_MATRIX) * NORMAL);
	vec2 dir = normalize((PROJECTION_MATRIX * vec4(n, 0.0)).xy + vec2(1e-6));
	clip.xy += dir * width_px * (VIEWPORT_SIZE.y / 720.0) * 2.0 / VIEWPORT_SIZE * clip.w;
	POSITION = clip;
}

void fragment() {
	ALBEDO = ink.rgb;
	// FOG is blended after the output's sRGB conversion, so hand it linear colour
	vec3 hz = mix(haze.rgb / 12.92, pow((haze.rgb + 0.055) / 1.055, vec3(2.4)), step(0.04045, haze.rgb));
	FOG = vec4(hz, smoothstep(haze_start, haze_end, length(VERTEX)));
}
