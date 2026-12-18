shader_type spatial;
// Inverted-hull ink outline.
render_mode unshaded, cull_front;

uniform vec4 ink : source_color = vec4(0.05, 0.04, 0.08, 1.0);
uniform float width = 0.008;

void vertex() {
	VERTEX += NORMAL * width;
}

void fragment() {
	ALBEDO = ink.rgb;
}
