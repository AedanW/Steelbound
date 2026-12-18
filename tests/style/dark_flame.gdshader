shader_type spatial;
// "Black glow" for daylight: an unlit dark flame drawn over the eye, always
// facing the camera. It darkens instead of adding light, so it reads on bright
// scenes where real glow washes out. t < 0 uses TIME; the test sets t per frame.
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled;

uniform vec4 core : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec4 edge : source_color = vec4(0.16, 0.02, 0.12, 1.0);
uniform float t = -1.0;
uniform float seed = 0.0;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

float h(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	float tt = (t < 0.0 ? TIME : t) + seed;
	vec2 p = vec2(UV.x - 0.5, 1.0 - UV.y);      // x centred, y 0 at the base
	// rising, wobbling noise field
	float n = vnoise(vec2(p.x * 7.0, p.y * 5.0 - tt * 4.5)) * 0.65
	        + vnoise(vec2(p.x * 15.0 + 3.0, p.y * 11.0 - tt * 7.0)) * 0.35;
	p.x += (n - 0.5) * 0.22 * p.y;
	// soft ball around the eye, a flame body that tapers upward
	float ball = 1.0 - smoothstep(0.17, 0.26, length(p - vec2(0.0, 0.24)));
	float width = 0.3 * (1.0 - smoothstep(0.15, 0.95, p.y));
	float body = 1.0 - smoothstep(width - 0.06, width, abs(p.x));
	// noise eats the upper body into licking tongues
	float eaten = smoothstep(0.25, 0.85, p.y) * 0.9;
	float shape = max(ball, body * step(eaten, n + 0.15));
	float a = shape * smoothstep(0.0, 0.08, p.y);
	float inner = 1.0 - smoothstep(0.05, 0.2, length(p - vec2(0.0, 0.22)) - n * 0.05);
	ALBEDO = mix(edge.rgb, core.rgb, clamp(inner + 0.55, 0.0, 1.0));
	ALPHA = a;
}
