extends CanvasLayer
## HOPE'S JOURNAL: the window.
## Handles open/close, the animation, the dimming, freezing Hope, the J key,
## click-outside-to-close and the tabs. It knows nothing about quests: each page
## (a child of Book/Pages) fills itself in through a refresh() method.
##
## Other scripts reach it through the "journal" group:
##   get_tree().call_group("journal", "toggle")
##   get_tree().call_group("journal", "open_after_delay", 3.0)

signal about_to_open   ## pages refresh themselves on this
signal opened
signal closed

const DEBUG := true               ## print why an open request was refused
const ANIM_TIME := 0.30           ## seconds; closing is the same animation backwards
const SLIDE_PIXELS := 36.0        ## how far the book travels while it fades in
const AUTO_OPEN_GIVE_UP := 30.0   ## open_after_delay stops waiting after this long

@onready var dim: ColorRect = $Dim
@onready var book: Control = $Book
@onready var pages: Control = $Book/Pages
@onready var tab_quests: TextureButton = $Book/TabQuests
@onready var tab_teal: TextureButton = $Book/TabTeal
@onready var tab_yellow: TextureButton = $Book/TabYellow

var is_open := false
var progress := 0.0: set = _set_progress   ## 0 = closed, 1 = open; the tween drives it

var _tween: Tween
var _froze_player := false
var _day_expired := false
var _auto_token := 0


func _ready() -> void:
	add_to_group("journal")
	visible = false
	progress = 0.0
	dim.gui_input.connect(_on_dim_gui_input)
	tab_quests.pressed.connect(show_page.bind(0))
	tab_teal.pressed.connect(show_page.bind(1))
	tab_yellow.pressed.connect(show_page.bind(2))
	for page in pages.get_children():
		if page.has_method("refresh"):
			about_to_open.connect(page.refresh)
	GameClock.day_time_expired.connect(_on_day_time_expired)
	GameState.day_started.connect(_on_day_started)
	show_page(0)


func _unhandled_input(event: InputEvent) -> void:
	if DebugPanel.is_open:
		return
	if event.is_action_pressed("journal_toggle"):
		get_viewport().set_input_as_handled()
		toggle()


func toggle() -> void:
	if is_open:
		close()
	else:
		open()


func open() -> void:
	if is_open:
		return
	var why := _blocker()
	if why != "":
		if DEBUG:
			print("Journal: not opening, ", why)
		return
	is_open = true
	about_to_open.emit()
	show_page(0)                      # always open on the quests page
	visible = true
	_freeze_player(true)
	_animate_to(1.0, Tween.EASE_OUT)


func close() -> void:
	if not is_open:
		return
	is_open = false
	_freeze_player(false)
	_animate_to(0.0, Tween.EASE_IN)


func open_after_delay(delay: float = 3.0) -> void:
	## Used for the automatic opens. Waits `delay`, then keeps waiting for a quiet
	## moment (no conversation, fade or animation) before opening.
	_auto_token += 1
	var token := _auto_token
	await get_tree().create_timer(delay).timeout
	var waited := 0.0
	while token == _auto_token and not is_open and _blocker() != "" and waited < AUTO_OPEN_GIVE_UP:
		await get_tree().create_timer(0.25).timeout
		waited += 0.25
	if token == _auto_token and not is_open:
		open()


func show_page(index: int) -> void:
	if index >= pages.get_child_count():
		return                        # the tab exists but its page isn't built yet
	for i in pages.get_child_count():
		pages.get_child(i).visible = (i == index)


# ---------------------------------------------------------------- internals

func _blocker() -> String:
	## "" means it is fine to open; otherwise the reason it is not.
	if _day_expired:
		return "the day is over"
	if Dialogic.current_timeline != null:
		return "a conversation is running"
	var p = _get_player()
	if p == null:
		return "no player in the scene"
	if p.frozen:
		return "Hope is frozen (a fade or day change)"
	if not p.can_move:
		return "Hope is mid-animation"
	if p.stooping:
		return "Hope is at the water"
	if p.current_state != Enum.State.DEFAULT:
		return "Hope is shopping, fishing or building"
	if BuildingManager.is_busy():
		return "a door or building transition is running"
	return ""


func _get_player():
	return get_tree().get_first_node_in_group("player")


func _freeze_player(on: bool) -> void:
	var p = _get_player()
	if p == null:
		return
	if on:
		p.frozen = true
		_froze_player = true
	elif _froze_player:
		p.frozen = false
		_froze_player = false


func _animate_to(target: float, easing: Tween.EaseType) -> void:
	if _tween != null:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(easing)
	_tween.tween_property(self, "progress", target, ANIM_TIME * absf(target - progress))
	_tween.finished.connect(_on_anim_finished)


func _set_progress(value: float) -> void:
	progress = value
	dim.modulate.a = value
	book.modulate.a = value
	book.position.y = roundf((1.0 - value) * SLIDE_PIXELS)


func _on_anim_finished() -> void:
	if is_open:
		opened.emit()
	else:
		visible = false
		closed.emit()


func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		close()


func _on_day_time_expired() -> void:
	_day_expired = true
	close()                           # so bedtime is never held up by an open journal


func _on_day_started(_day: int, _chapter: int) -> void:
	_day_expired = false
