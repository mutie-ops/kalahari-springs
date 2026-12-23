class_name HouseholdWater
extends Area2D
## One of these sits at each home's "cluster of water buckets" (by the front door).
## It knows how many people live there, how much water they need per day, and how
## much water is on hand. NPCs ask it "do I need water?" and hand water to it.
##
## WHAT IT DOES
##  - The Inspector shows a menu of households (from Min-Daily-Water-Reqs.md).
##  - The stock (litres on hand) lives in GameState.household_water, so it is saved
##    with the rest of the game and carries over from day to day.
##  - Once each morning (when GameState.day_started fires) the household uses its daily
##    minimum: that amount is subtracted from the stock, never below zero. Nothing
##    drains during the day.
##  - needs_water() is the check Naledi makes at the cluster: is the stock below the
##    goal? (Normally goal = the daily minimum. Make Goal Multiplier bigger for a
##    household that likes to overstock, such as the Travellers Rest.)
##
## This is the cluster of buckets by a home's front door. As in the spring basin, the
## Area2D's CollisionShape2D decides when HOPE is close enough to pour her roller in
## (water_action key), and the Sprite2D is the art. NPCs do not use the shape: they walk
## a route and act in code. An optional Marker2D child called BucketSpot says where an
## empty bucket or roller is put down.
## Set Collision Layer to 0. The Collision Mask is widened in _ready() to include Hope
## (layer 2) and the characters (layer 4), so you do not need to set it by hand.
##
## STATUS LABEL
## A small panel above the cluster shows the household's name and its water:
##     Naledi/Lindi Home
##     90 L · needs 75 a day
## It is hidden until Hope or any NPC stands in the cluster's CollisionShape2D (or an
## NPC delivers water). It fades in, stays up for at least Min Display Time, then
## fades out once everyone has left. Players may see litres here; the stoop droplet
## meter stays symbolic.

signal stock_changed(liters: float)

enum Household {
	CUSTOM,
	NALEDI_HOMESTEAD,
	GOGO_HOMESTEAD,
	CHARITY_HOMESTEAD,
	AMOS_HOMESTEAD,
	PETRUS_HOMESTEAD,
	DUMI_HOMESTEAD,
	ZANELE_HOMESTEAD,
	LEBO_HOMESTEAD,
	EZEKIEL_FARM,
	TRAVELLERS_REST,
}

## [building id, people, minimum litres per day, name shown to the player]
## — from Min-Daily-Water-Reqs.md
const TABLE := {
	Household.NALEDI_HOMESTEAD: ["naledi_homestead", 2, 75.0, "Naledi/Lindi Home"],
	Household.GOGO_HOMESTEAD: ["gogo_homestead", 2, 75.0, "Gogo/Sipho Home"],
	Household.CHARITY_HOMESTEAD: ["charity_homestead", 4, 120.0, "Charity's Home"],
	Household.AMOS_HOMESTEAD: ["amos_homestead", 1, 45.0, "Amos's Home"],
	Household.PETRUS_HOMESTEAD: ["petrus_homestead", 2, 75.0, "Petrus's Home"],
	Household.DUMI_HOMESTEAD: ["dumi_homestead", 3, 100.0, "Dumi's Home"],
	Household.ZANELE_HOMESTEAD: ["zanele_homestead", 3, 100.0, "Zanele's Home"],
	Household.LEBO_HOMESTEAD: ["lebo_homestead", 2, 75.0, "Lebo's Home"],  # tag still unconfirmed
	Household.EZEKIEL_FARM: ["ezekiel_farm", 1, 45.0, "Ezekiel's Farm"],
	Household.TRAVELLERS_REST: ["travellers_rest", 1, 45.0, "Travellers Rest"],  # baseline; guests add more
}

## Status-label look. Tune these.
# Matches the HUD clock (hud.tscn: ClockLabel). The label is drawn at "HUD scale": it sits in
# the game world, so _refresh_label() scales it by 1 / camera zoom, which cancels the camera's
# zoom and makes these numbers mean the same screen pixels as the clock's.
# The fill is a little see-through (alpha 0.9); the clock's is fully opaque.
const LABEL_FONT_SIZE := 20
const LABEL_PANEL_COLOR := Color(0.08627451, 0.2901961, 0.1764706, 0.9)
const LABEL_BORDER_COLOR := Color(0.85490197, 0.7254902, 0.53333336, 1.0)
const LABEL_BORDER_WIDTH := 3
const LABEL_CORNER_RADIUS := 8
const LABEL_MARGIN_X := 12
const LABEL_MARGIN_Y := 6
const POLL_INTERVAL := 0.1       # seconds between "who is standing here?" checks
const CHARACTER_LAYERS := 2 | 8  # layer 2 = Hope, layer 4 = characters (bit values)

## Pick the household from the menu. Choose CUSTOM to type your own values below.
@export var household: Household = Household.NALEDI_HOMESTEAD

@export_group("Custom household (only when Household = Custom)")
@export var custom_id: String = ""
@export var custom_people: int = 1
@export var custom_min_liters: float = 45.0
## Name shown on the status label. Blank = built from Custom Id.
@export var custom_display_name: String = ""

@export_group("Water")
## 0 = use the table. Anything above 0 replaces the table's daily minimum.
@export var min_daily_override: float = 0.0
## Litres on hand in a brand-new game. (Carry-over after that is automatic.)
@export var starting_stock: float = 0.0
## 1.0 = the household fetches until it holds one day's minimum.
## 2.0 = it likes to hold two days' worth (e.g. the Travellers Rest).
@export var goal_multiplier: float = 1.0
## The most the household can store. Water delivered beyond this is lost.
@export var storage_capacity: float = 500.0
## Safety cap on fetch trips per day. 0 = no cap.
@export var max_trips_per_day: int = 8

@export_group("Status label")
## The panel above the cluster. Hidden until someone walks up to the cluster.
@export var show_status_label: bool = true
## Blank = use the name from the table (e.g. "Naledi/Lindi Home").
@export var display_name_override: String = ""
## The label stays up at least this long (seconds), counted from the start of the fade-in.
@export var min_display_time: float = 3.0
@export var fade_in_time: float = 0.25
@export var fade_out_time: float = 0.4
## Bottom-centre of the panel, relative to this node.
@export var label_offset: Vector2 = Vector2(0, -30)

var trips_today: int = 0

var _label: Label = null
var _busy: bool = false
var _label_up: bool = false        # true while the label is showing or fading in
var _hold_until: float = 0.0       # seconds; the label may not start fading out before this
var _poll_timer: float = 0.0
var _fade: Tween = null
var _claims: Array = []            # NPCs who said "I'm at the cluster" (see claim_visit)


func _ready() -> void:
	add_to_group("household_water")
	var id := household_id()
	if id == "":
		push_warning("HouseholdWater '%s' has no household id (Custom needs a Custom Id)." % name)
		return
	for other in get_tree().get_nodes_in_group("household_water"):
		if other != self and other is HouseholdWater and other.household_id() == id:
			push_warning("Two HouseholdWater nodes use the id '%s'. Keep one." % id)
	if not GameState.household_water.has(id):
		GameState.household_water_set(id, starting_stock)

	GameState.day_started.connect(_on_day_started)

	# Hope AND the NPCs should be noticed by this area.
	collision_mask |= CHARACTER_LAYERS

	if show_status_label:
		_build_label()
		stock_changed.connect(func(_l): _refresh_label())


# ── what this household is ─────────────────────────────────────────
func household_id() -> String:
	if household == Household.CUSTOM:
		return custom_id
	return str(TABLE[household][0])


func display_name() -> String:
	## The name the player sees, e.g. "Naledi/Lindi Home".
	if display_name_override != "":
		return display_name_override
	if household == Household.CUSTOM:
		if custom_display_name != "":
			return custom_display_name
		return custom_id.replace("_", " ").capitalize()
	return str(TABLE[household][3])


func people() -> int:
	if household == Household.CUSTOM:
		return custom_people
	return int(TABLE[household][1])


func min_daily_liters() -> float:
	if min_daily_override > 0.0:
		return min_daily_override
	if household == Household.CUSTOM:
		return custom_min_liters
	return float(TABLE[household][2])


func goal_liters() -> float:
	return min_daily_liters() * maxf(goal_multiplier, 0.0)


# ── the stock ──────────────────────────────────────────────────────
func stock() -> float:
	return GameState.household_water_get(household_id())


func needs_water() -> bool:
	## The check Naledi makes at the cluster of buckets.
	return stock() < goal_liters() - 0.001


func shortfall() -> float:
	return maxf(goal_liters() - stock(), 0.0)


func deliver(liters: float) -> float:
	## Adds water (an emptied bucket or roller). Returns how much was actually stored.
	var id := household_id()
	var before := stock()
	var accepted := clampf(liters, 0.0, maxf(storage_capacity - before, 0.0))
	if accepted > 0.0:
		GameState.household_water_set(id, before + accepted)
		stock_changed.emit(stock())
		_show_label()   # a delivery is always visible, even if the carrier stands outside the shape
	return accepted


func consume(liters: float) -> void:
	var before := stock()
	var after := maxf(before - liters, 0.0)
	if not is_equal_approx(before, after):
		GameState.household_water_set(household_id(), after)
		stock_changed.emit(after)


func space_left() -> float:
	return maxf(storage_capacity - stock(), 0.0)


func bucket_spot_position() -> Vector2:
	## Where an empty bucket or roller is put down: the BucketSpot marker if there is one.
	var spot := get_node_or_null("BucketSpot") as Node2D
	return spot.global_position if spot != null else global_position


# ── Hope pours her roller in ───────────────────────────────────────
func _process(delta: float) -> void:
	_poll_label(delta)
	if DebugPanel.is_open or _busy or not Input.is_action_just_pressed("water_action"):
		return
	if _busy or not Input.is_action_just_pressed("water_action"):
		return
	for body in get_overlapping_bodies():
		if body.is_in_group("player") and body.has_hippo_roller:
			_hope_pours(body)
			return


func _hope_pours(player: Node) -> void:
	var item = player.get_carried_item() if player.has_method("get_carried_item") else null
	if item == null or item.is_empty():
		print("Cluster %s: Hope's roller is empty." % household_id())
		return
	if space_left() <= 0.0:
		print("Cluster %s: storage is full." % household_id())
		return
	_busy = true
	if player.has_method("stoop"):
		await player.stoop(false)
	var accepted := deliver(minf(item.water, space_left()))
	player.pour_water(accepted)
	_busy = false


# ── fetch trips (used by the NPC routine) ──────────────────────────
func can_start_trip() -> bool:
	return max_trips_per_day <= 0 or trips_today < max_trips_per_day


func record_trip() -> void:
	trips_today += 1


# ── finding a household from anywhere ──────────────────────────────
static func find_by_id(tree: SceneTree, id: String) -> HouseholdWater:
	for n in tree.get_nodes_in_group("household_water"):
		var h := n as HouseholdWater
		if h != null and h.household_id() == id:
			return h
	return null


# ── internals ──────────────────────────────────────────────────────
func _on_day_started(_day: int, _chapter: int) -> void:
	## The morning rollover: the household uses its daily minimum, all at once.
	trips_today = 0
	_claims.clear()          # a new day starts fresh; no claim can outlive an abandoned plan
	consume(min_daily_liters())


# ── the status label ──────────────────────────────────────────────
func _build_label() -> void:
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", LABEL_FONT_SIZE)
	# No font or colour override: like the clock, it uses the project's default font and white text.
	var panel := StyleBoxFlat.new()
	panel.bg_color = LABEL_PANEL_COLOR
	panel.border_color = LABEL_BORDER_COLOR
	panel.set_border_width_all(LABEL_BORDER_WIDTH)
	panel.set_corner_radius_all(LABEL_CORNER_RADIUS)
	panel.content_margin_left = LABEL_MARGIN_X
	panel.content_margin_right = LABEL_MARGIN_X
	panel.content_margin_top = LABEL_MARGIN_Y
	panel.content_margin_bottom = LABEL_MARGIN_Y
	_label.add_theme_stylebox_override("normal", panel)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.z_as_relative = false
	_label.z_index = 100               # above sprites and characters
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.modulate.a = 0.0
	_label.visible = false
	add_child(_label)
	_refresh_label()


func _refresh_label() -> void:
	if _label == null:
		return
	_label.text = "%s\n%d L · needs %d a day" % [display_name(), roundi(stock()), roundi(min_daily_liters())]
	# Draw at HUD scale: cancel the camera zoom so the label is the same size as the clock.
	var s := _screen_scale()
	_label.scale = s
	_label.reset_size()   # shrink to fit the text
	_label.position = label_offset + Vector2(-_label.size.x * 0.5 * s.x, -_label.size.y * s.y)


func _screen_scale() -> Vector2:
	var cam := get_viewport().get_camera_2d()
	var zoom := cam.zoom if cam != null else Vector2.ONE
	return Vector2(1.0 / maxf(zoom.x, 0.01), 1.0 / maxf(zoom.y, 0.01))


func _poll_label(delta: float) -> void:
	if _label == null:
		return
	_poll_timer += delta
	if _poll_timer < POLL_INTERVAL:
		return
	_poll_timer = 0.0
	if _count_visitors() > 0 or _now() < _hold_until:
		_show_label()
	elif _label_up:
		_hide_label()


func claim_visit(who: Node) -> void:
	## An NPC calls this when she walks up to the cluster ("I'm here"), and release_visit()
	## when she walks away. The label stays up for as long as anyone holds a claim. This is
	## exact, unlike the shape test below, which only sees a body whose collision shape
	## touches the cluster's shape (an NPC's shape is a small rectangle at her feet).
	if who != null and not _claims.has(who):
		_claims.append(who)
	_show_label()


func release_visit(who: Node) -> void:
	_claims.erase(who)


func _count_visitors() -> int:
	## Everyone currently "at" the cluster: NPCs who claimed a visit, plus Hope or any NPC
	## whose body overlaps the cluster's shape. Anyone hidden (e.g. indoors) is ignored.
	var n := 0
	for who in _claims.duplicate():
		if not is_instance_valid(who):
			_claims.erase(who)
			continue
		var claimant := who as CanvasItem
		if claimant == null or claimant.is_visible_in_tree():
			n += 1
	for body in get_overlapping_bodies():
		if not (body.is_in_group("player") or body is NpcBase):
			continue
		var item := body as CanvasItem
		if item != null and not item.is_visible_in_tree():
			continue
		n += 1
	return n


func _show_label() -> void:
	if _label == null or _label_up:
		return
	_label_up = true
	_hold_until = _now() + min_display_time
	_refresh_label()
	_label.visible = true
	_fade_to(1.0, fade_in_time, false)


func _hide_label() -> void:
	_label_up = false
	_fade_to(0.0, fade_out_time, true)


func _fade_to(alpha: float, seconds: float, hide_when_done: bool) -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_fade = create_tween()
	_fade.tween_property(_label, "modulate:a", alpha, seconds)
	if hide_when_done:
		_fade.tween_callback(func(): _label.visible = false)


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _unhandled_input(event: InputEvent) -> void:
	if not GameClock.DEBUG_KEYS or DebugPanel.is_open:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_H:
		print("DEBUG water: %s  stock %.1f L  goal %.1f L  trips today %d" % [household_id(), stock(), goal_liters(), trips_today])
