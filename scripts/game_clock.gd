extends Node
## GameClock — the village clock. hour runs 0.0 to 24.0 (14.5 = 2:30 pm).
##
## level.gd tells it how the day is set up (start hour, end hour, length in REAL
## seconds), calls start_day() every morning and advance(delta) every frame.
## Everything else just reads  hour  or  day_progress  (0.0 = dawn, 1.0 = day over).
##
## DAY LENGTH
## day_length_seconds is how many real seconds one whole day lasts.
## It is safe to change in the middle of a day: the clock tracks progress (0..1),
## not elapsed seconds, so the time of day never jumps. It does NOT change walking
## speed or animation, so a trip across the village still takes the same real time.
##     180 = quick testing        840 = the shipped game (14 min, like Stardew Valley)
##
## DEBUG KEYS (only while DEBUG_KEYS is true)
##     .  (period)       double the day length  (time runs half as fast)
##     ,  (comma)        halve the day length   (time runs twice as fast)
##     '  (apostrophe)   set the day length to 840 s, the shipped length
##     /  (slash)        pause / resume the clock

signal hour_changed(hour: float)    # fires every 10 in-game minutes
signal day_time_expired             # fires once per day, when the day's time runs out

const DEBUG_KEYS := true            # set to false before shipping
const MIN_DAY_LENGTH := 10.0
const MAX_DAY_LENGTH := 7200.0
const RELEASE_DAY_LENGTH := 840.0

var day_start_hour: float = 6.0
var day_end_hour: float = 24.0
var day_length_seconds: float = 360.0
var day_progress: float = 0.0       # 0.0 at dawn, 1.0 when the day is over
var running: bool = true            # false = clock paused (debug)

var debug_offset: float = 0.0       # nudged by the [ and ] test keys; reset every morning

var hour: float = 9.0:
	set(value):
		hour = fposmod(value, 24.0)
		var tick := floori(hour * 6.0)          # 6 ticks per hour = 10-minute steps
		if tick != _last_tick:
			_last_tick = tick
			hour_changed.emit(float(tick) / 6.0)

var _last_tick: int = 54                        # 9.0 * 6
var _expired: bool = false


# ── setup (called by level.gd) ─────────────────────────────────────
func configure(start_hour: float, end_hour: float, length_seconds: float) -> void:
	day_start_hour = start_hour
	day_end_hour = end_hour
	day_length_seconds = clampf(length_seconds, MIN_DAY_LENGTH, MAX_DAY_LENGTH)


func start_day() -> void:
	## A new morning: back to dawn, debug nudges cleared, clock running.
	day_progress = 0.0
	debug_offset = 0.0
	_expired = false
	running = true
	_update_hour()


func advance(delta: float) -> void:
	## Call once per frame. Does nothing while paused or after the day has expired.
	if not running or _expired:
		return
	day_progress = minf(day_progress + delta / day_length_seconds, 1.0)
	if day_progress >= 1.0:
		_expired = true
		hour = day_end_hour - 0.01              # freeze at 11:59 p.m.
		print("GameClock: day expired. listeners = ", day_time_expired.get_connections().size())
		day_time_expired.emit()
	else:
		_update_hour()


func set_day_length(seconds: float) -> void:
	## Safe mid-day: progress is kept, so the time of day does not jump.
	day_length_seconds = clampf(seconds, MIN_DAY_LENGTH, MAX_DAY_LENGTH)
	_announce("Day length: %d s  (%.1f s per game hour)" % [int(day_length_seconds), seconds_per_hour()])


# ── information ────────────────────────────────────────────────────
func seconds_per_hour() -> float:
	## Real seconds that one game hour lasts right now.
	var span := day_end_hour - day_start_hour
	if span <= 0.0:
		return day_length_seconds
	return day_length_seconds / span


func is_between(open_hour: float, close_hour: float) -> bool:
	return hour >= open_hour and hour < close_hour


func format_time(h: float) -> String:
	var total_minutes := int(round(h * 60.0)) % (24 * 60)
	var hh := floori(total_minutes / 60.0)
	var mm := total_minutes % 60
	var suffix := "a.m." if hh < 12 else "p.m."
	var h12 := hh % 12
	if h12 == 0:
		h12 = 12
	if mm == 0:
		return "%d %s" % [h12, suffix]
	return "%d:%02d %s" % [h12, mm, suffix]


# ── internals ──────────────────────────────────────────────────────
func _update_hour() -> void:
	var span := day_end_hour - day_start_hour
	var h := day_start_hour + day_progress * span + debug_offset
	hour = clampf(h, 0.0, day_end_hour - 0.01)


func _unhandled_input(event: InputEvent) -> void:
	if not DEBUG_KEYS:
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_PERIOD:
			set_day_length(day_length_seconds * 2.0)
		KEY_COMMA:
			set_day_length(day_length_seconds * 0.5)
		KEY_APOSTROPHE:
			set_day_length(RELEASE_DAY_LENGTH)
		KEY_SLASH:
			running = not running
			_announce("Clock running" if running else "Clock paused")


func _announce(text: String) -> void:
	print("DEBUG clock: ", text)
	var manager := get_node_or_null("/root/BuildingManager")
	if manager != null and manager.has_method("show_message"):
		manager.show_message(text)
