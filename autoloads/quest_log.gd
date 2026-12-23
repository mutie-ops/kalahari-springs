extends Node
## QUEST LOG (autoload name: QuestLog)
##
## Turns the GameState.quest_* flags into the rows shown on the journal's
## Quests page. It owns three jobs:
##   1. Load the wording for every quest from res://data/quest_copy.csv.
##   2. Remember the ORDER in which quests were activated and completed
##      (saved with the game, inside GameState).
##   3. Notice when a flag changes and emit `changed`, so an open journal
##      can redraw itself.
##
## The flags stay the single source of truth: dialogue keeps writing
## `set {GameState.quest_x} = "active"` exactly as before, and nothing in the
## dialogue files needs to change.
##
## Row order, newest first:
##   To-Do = active quests (most recently activated on top), then the teaser
##           prompts for through-line quests that are still "inactive".
##   Done  = completed quests (most recently completed on top).

signal changed   ## fired when a quest flag changes or a teaser appears

const COPY_PATH := "res://data/quest_copy.csv"
const POLL_SECONDS := 1.0
const FALLBACK_TEASER_TITLE := "Something is waiting for you"
const FALLBACK_TEASER_DESC := "It might be worth asking around."

var _copy: Dictionary = {}          ## quest_id -> {column name: text}
var _flags: Array[String] = []      ## every quest flag, in copy-file order
var _signature := ""


func _ready() -> void:
	_load_copy()
	_discover_flags()
	if OS.is_debug_build():
		_validate()
	Dialogic.timeline_ended.connect(sync)
	GameState.day_started.connect(func(_day: int, _chapter: int) -> void: sync())
	var timer := Timer.new()
	timer.wait_time = POLL_SECONDS
	timer.autostart = true
	timer.timeout.connect(sync)
	add_child(timer)
	sync()


## Look for changes. Cheap enough to call whenever (about 50 string reads).
func sync() -> void:
	var activated: Array = GameState.journal_activation_order
	var completed: Array = GameState.journal_completion_order
	for flag in _flags:
		var state := _state(flag)
		if state != "inactive" and not activated.has(flag):
			activated.append(flag)
		if state == "complete" and not completed.has(flag):
			completed.append(flag)
	var signature := _make_signature()
	if signature != _signature:
		_signature = signature
		changed.emit()


## What the Quests page shows: {"todo": [...], "done": [...]}.
## Each entry is {"kind": "active" | "prompt" | "done", "title", "desc"}.
func get_entries() -> Dictionary:
	var todo: Array = []
	var done: Array = []
	var activated: Array = GameState.journal_activation_order
	var completed: Array = GameState.journal_completion_order
	for i in range(activated.size() - 1, -1, -1):
		var flag: String = activated[i]
		if _state(flag) == "active" and _is_shown(flag):
			todo.append(_entry("active", flag))
	for flag in _teaser_flags():
		todo.append(_teaser_entry(flag))
	for i in range(completed.size() - 1, -1, -1):
		var flag: String = completed[i]
		if _state(flag) == "complete" and _is_shown(flag):
			done.append(_entry("done", flag))
	return {"todo": todo, "done": done}


# ------------------------------------------------------------ teasers

## Through-line quests of the current chapter that the player has not started,
## once the chapter has run at least MIN_DAYS_PER_CHAPTER days.
func _teaser_flags() -> Array:
	var out: Array = []
	if GameState.days_in_chapter < GameState.MIN_DAYS_PER_CHAPTER:
		return out
	for flag in GameState.incomplete_through_line(GameState.chapter):
		if _state(flag) == "inactive":
			out.append(flag)
	return out


# ------------------------------------------------------------ entries

func _entry(kind: String, flag: String) -> Dictionary:
	var row: Dictionary = _copy.get(flag, {})
	var title: String = row.get("title", "")
	if title.is_empty():
		title = flag.trim_prefix("quest_").replace("_", " ").capitalize()
	return {"kind": kind, "title": title, "desc": row.get("description", "")}


func _teaser_entry(flag: String) -> Dictionary:
	var row: Dictionary = _copy.get(flag, {})
	var title: String = row.get("teaser_title", "")
	var desc: String = row.get("teaser_description", "")
	return {
		"kind": "prompt",
		"title": FALLBACK_TEASER_TITLE if title.is_empty() else title,
		"desc": FALLBACK_TEASER_DESC if desc.is_empty() else desc,
	}


## A quest listed with show = "no" in the copy file never appears in the journal.
func _is_shown(flag: String) -> bool:
	var row: Dictionary = _copy.get(flag, {})
	return row.get("show", "yes").to_lower() != "no"


func _state(flag: String) -> String:
	var value = GameState.get(flag)
	return "inactive" if value == null else str(value)


func _make_signature() -> String:
	var parts: PackedStringArray = []
	for flag in _flags:
		parts.append(_state(flag))
	for flag in _teaser_flags():
		parts.append("t:" + flag)
	return ",".join(parts)


# ------------------------------------------------------------ loading

func _load_copy() -> void:
	_copy.clear()
	var file := FileAccess.open(COPY_PATH, FileAccess.READ)
	if file == null:
		push_error("QuestLog: cannot open %s (error %d). In the Import dock set the file to 'Keep File', and add *.csv to the export filters." % [COPY_PATH, FileAccess.get_open_error()])
		return
	var header: PackedStringArray = file.get_csv_line()
	if header.size() > 0:
		header[0] = header[0].trim_prefix("\uFEFF")   # Excel adds this marker
	for i in header.size():
		header[i] = header[i].strip_edges().to_lower()
	while not file.eof_reached():
		var cells: PackedStringArray = file.get_csv_line()
		if cells.size() < 2:
			continue                                   # blank line
		var row := {}
		for i in mini(header.size(), cells.size()):
			row[header[i]] = cells[i].strip_edges()
		var id: String = row.get("quest_id", "")
		if not id.is_empty():
			_copy[id] = row


func _discover_flags() -> void:
	_flags.clear()
	for id in _copy.keys():                            # copy-file order
		if _is_flag(id):
			_flags.append(id)
	for prop in GameState.get_property_list():         # any flag the file forgot
		var name: String = prop.name
		if _is_flag(name) and not _flags.has(name):
			_flags.append(name)


func _is_flag(name: String) -> bool:
	if not name.begins_with("quest_"):
		return false
	for prop in GameState.get_property_list():
		if prop.name == name:
			return prop.type == TYPE_STRING and (prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0
	return false


## Debug builds only: say so in the Output panel when the copy file and
## GameState disagree.
func _validate() -> void:
	for flag in _flags:
		if not _copy.has(flag):
			push_warning("QuestLog: %s has no row in quest_copy.csv" % flag)
	for id in _copy.keys():
		if not _flags.has(id):
			push_warning("QuestLog: quest_copy.csv lists %s, which is not a GameState flag" % id)
