extends Control
## The Quests page of Hope's Journal.
## Project 1: shows demo rows so the layout, scrolling and scrollbar can be tuned.
## Project 2: refresh() will read the real quest data. show_entries() stays as is.
##
## One Dictionary per row:
##   { "kind": "active" | "prompt" | "done", "title": String, "desc": String }

const ROW_SCENE := preload("res://scenes/ui/journal/quest_row.tscn")
const HEADER_SCENE := preload("res://scenes/ui/journal/section_header.tscn")
const SECTION_GAP := 16

# DEMO ONLY. Lower these limits (try 2 and 0) to watch the scrollbar hide itself.
const DEMO_TODO_LIMIT := 99
const DEMO_DONE_LIMIT := 99
const DEMO_TODO := [
	{"kind": "active", "title": "Clean the Borehole", "desc": "Help the water team clear debris from the borehole so water can flow again."},
	{"kind": "active", "title": "Build a Hippo Roller", "desc": "Gather the parts and work with Ezekiel to build a Hippo Roller for the village."},
	{"kind": "active", "title": "Plant a Drought Garden", "desc": "Start a water-wise garden at your homestead using hardy, local seeds."},
	{"kind": "active", "title": "Prepare for the Market", "desc": "Collect supplies and fresh produce to sell at this week's community market."},
	{"kind": "active", "title": "A Very Long Quest Title That Needs To Wrap Onto A Second Line", "desc": "A deliberately long description so you can check that wrapping looks right: Charity has been looking for you at the spring, and the petition could use a few more signatures before the week is out."},
	{"kind": "prompt", "title": "Something is waiting for you", "desc": "Charity has been looking for you. It might be worth a visit."},
]
const DEMO_DONE := [
	{"kind": "done", "title": "Meet the Community", "desc": "Introduce yourself to the people of Kalahari Springs."},
	{"kind": "done", "title": "Find a Place to Stay", "desc": "Settle into your new home and get to know the neighborhood."},
	{"kind": "done", "title": "Collect Water Samples", "desc": "Help the water team gather samples from the dry riverbed."},
]

@onready var scroll: ScrollContainer = $Scroll
@onready var list: VBoxContainer = $Scroll/List
@onready var bar: VScrollBar = $Scrollbar


func _ready() -> void:
	bar.step = 1.0
	bar.value_changed.connect(_on_bar_value_changed)


func refresh() -> void:
	## The Journal calls this every time it opens.
	show_entries(DEMO_TODO.slice(0, DEMO_TODO_LIMIT), DEMO_DONE.slice(0, DEMO_DONE_LIMIT), true)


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
