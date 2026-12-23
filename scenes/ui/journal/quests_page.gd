extends Control
## The Quests page of Hope's Journal.
## The rows come from QuestLog (quest flags + res://data/quest_copy.csv).
## This script only draws them.
##
## One Dictionary per row:
##   { "kind": "active" | "prompt" | "done", "title": String, "desc": String }

const ROW_SCENE := preload("res://scenes/ui/journal/quest_row.tscn")
const HEADER_SCENE := preload("res://scenes/ui/journal/section_header.tscn")
const SECTION_GAP := 16

@onready var scroll: ScrollContainer = $Scroll
@onready var list: VBoxContainer = $Scroll/List
@onready var bar: VScrollBar = $Scrollbar


func _ready() -> void:
	bar.step = 1.0
	bar.value_changed.connect(_on_bar_value_changed)
	QuestLog.changed.connect(_on_quest_log_changed)


func refresh() -> void:
	## The Journal calls this every time it opens. Starts at the top.
	QuestLog.sync()
	var entries := QuestLog.get_entries()
	show_entries(entries.todo, entries.done, true)


func _on_quest_log_changed() -> void:
	## A quest changed while the journal is open: redraw, keep the scroll place.
	if not is_visible_in_tree():
		return
	var entries := QuestLog.get_entries()
	show_entries(entries.todo, entries.done, false)


func show_entries(todo: Array, done: Array, reset_scroll := false) -> void:
	var keep := scroll.scroll_vertical
	for child in list.get_children():
		list.remove_child(child)
		child.queue_free()
	_add_header("To-Do")
	for entry in todo:
		_add_row(entry)
	if not done.is_empty():
		_add_gap()
		_add_header("Done")
		for entry in done:
			_add_row(entry)
	await get_tree().process_frame     # let the layout settle, then restore the scroll
	scroll.scroll_vertical = 0 if reset_scroll else keep


func _add_header(text: String) -> void:
	var header := HEADER_SCENE.instantiate()
	list.add_child(header)
	header.setup(text)


func _add_gap() -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, SECTION_GAP)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list.add_child(gap)


func _add_row(entry: Dictionary) -> void:
	var row := ROW_SCENE.instantiate()
	list.add_child(row)
	row.setup(entry.get("kind", "active"), entry.get("title", ""), entry.get("desc", ""))


# The scrollbar only exists when the list is taller than the window it scrolls in.
func _process(_delta: float) -> void:
	if not is_visible_in_tree():
		return
	var content_h := list.get_combined_minimum_size().y
	var view_h := scroll.size.y
	var needed := content_h > view_h + 0.5
	bar.visible = needed
	if needed:
		bar.max_value = content_h
		bar.page = view_h
		bar.set_value_no_signal(scroll.scroll_vertical)


func _on_bar_value_changed(value: float) -> void:
	scroll.scroll_vertical = int(value)
