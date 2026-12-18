extends Node2D
## One shared pick-one panel over everything: a title, a few lines of text and
## big option buttons. Drafts, spoils, level-ups, shops and confirmations all
## use it. Asks queue up and show one at a time.

signal answered(index: int)

const PANEL_W := 820.0
const OPT_H := 70.0
const OPT_GAP := 12.0

var queue: Array = []  # [{title, body, options, cb}]
var current: Dictionary = {}
var press_inside := false


func _ready() -> void:
	visible = not current.is_empty()


func is_open() -> bool:
	return not current.is_empty()


func ask(title: String, body: String, options: Array, cb: Callable = Callable()) -> void:
	queue.append({"title": title, "body": body, "options": options, "cb": cb})
	if current.is_empty():
		_next()


func _next() -> void:
	current = queue.pop_front() if not queue.is_empty() else {}
	visible = not current.is_empty()
	queue_redraw()


## Choose option i of the panel on screen.
func pick(i: int) -> void:
	if current.is_empty():
		return
	var cb: Callable = current["cb"]
	current = {}
	visible = false
	answered.emit(i)
	if cb.is_valid():
		cb.call(i)
	if current.is_empty():
		_next()


## Show run events one after another (spoils, level-ups, drops, grafts,
## bounty picks, shops). Each answer goes to run.resolve(), which can add
## follow-ups; done is called when the last one is answered.
func present(run, events: Array, done: Callable = Callable()) -> void:
	if events.is_empty():
		if done.is_valid():
			done.call()
		return
	var ev: Dictionary = events[0]
	var rest: Array = events.slice(1)
	var c: Dictionary = run.event_choice(ev)
	ask(c["title"], c["body"], c["options"], func(i: int):
		var follow: Array = [] if ev.get("kind", "") == "text" else run.resolve(ev, i)
		present(run, follow + rest, done))


# ---------------------------------------------------------------- layout and input

func _panel_rect() -> Rect2:
	var size := get_viewport_rect().size
	var n: int = current.get("options", []).size()
	var h := 200.0 + n * (OPT_H + OPT_GAP)
	h = minf(h, size.y - 40.0)
	return Rect2(Vector2((size.x - PANEL_W) / 2.0, (size.y - h) / 2.0), Vector2(PANEL_W, h))


func option_rect(i: int) -> Rect2:
	var p := _panel_rect()
	var n: int = current.get("options", []).size()
	var top := p.position.y + p.size.y - n * (OPT_H + OPT_GAP) - 12.0
	return Rect2(Vector2(p.position.x + 30, top + i * (OPT_H + OPT_GAP)), Vector2(PANEL_W - 60, OPT_H))


func _input(event: InputEvent) -> void:
	if current.is_empty():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			press_inside = true
		elif press_inside:
			press_inside = false
			for i in current["options"].size():
				if option_rect(i).has_point(event.position):
					pick(i)
					break
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode >= KEY_1 and event.keycode <= KEY_9:
			var i: int = event.keycode - KEY_1
			if i < current["options"].size():
				pick(i)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton or event is InputEventScreenDrag or event is InputEventMouseMotion:
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


func _draw() -> void:
	if current.is_empty():
		return
	var size := get_viewport_rect().size
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.04, 0.75))
	var p := _panel_rect()
	draw_rect(p, Color(0.1, 0.1, 0.14, 0.97))
	draw_rect(p, Color(1, 0.8, 0.4, 0.6), false, 2.0)
	draw_string(font, p.position + Vector2(30, 50), str(current["title"]), HORIZONTAL_ALIGNMENT_LEFT, PANEL_W - 60, 32, Color(1, 0.85, 0.5))
	draw_multiline_string(font, p.position + Vector2(30, 88), str(current["body"]), HORIZONTAL_ALIGNMENT_LEFT, PANEL_W - 60, 19, 4, Color(1, 1, 1, 0.85))
	var opts: Array = current["options"]
	for i in opts.size():
		var r := option_rect(i)
		draw_rect(r, Color(1, 0.8, 0.4, 0.12))
		draw_rect(r, Color(1, 0.8, 0.4, 0.7), false, 2.0)
		draw_multiline_string(font, r.position + Vector2(18, 28), str(opts[i]), HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 36, 19, 2, Color(1, 1, 1, 0.95))
