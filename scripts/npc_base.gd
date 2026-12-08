class_name NpcBase
extends CharacterBody2D
## Base script for every NPC in Kalahari Springs (attach to the root of npc_base.tscn).
##
## What this script does for every NPC:
##   1. CARRY ANIMATIONS: swaps between four animation sets
##        none / bucket_empty / bucket_full / roller
##   2. ITEMS: picks up, carries, fills and puts down real Rollers and Buckets
##      (carryable.gd). Items remember whether they are full.
##   3. ROUTES: follows a path of Marker2D / PathPoint nodes under "Routes" in the level.
##      Which route is active is decided by the NPC's own script.
##   4. BUILDINGS: walks to a door and goes inside. Anything she is carrying is
##      left outside the door.
##   5. DIALOG: starts a Dialogic timeline when the player walks into InteractionArea.
##   6. STOOPING: crouches (back to camera) while a water droplet meter fills or drains.
##   7. SCRIPT CONTROL: a daily-plan script can take over with  directed = true  and then
##      use  await walk_route(...)  and  await stoop(...)  one step at a time.
##   8. DAILY PLANS: an NPC script can return a list of steps from _plan_for_today().
##      The plan is chosen ONCE each morning and then runs step by step (see routine_npc.gd).
##
## Each NPC's own script (e.g. naledi_npc.gd) only overrides two small functions:
##   _choose_place() -> String    where is she right now? ""=outdoors, or a building id
##   _choose_route() -> String    which route does she follow outdoors? ""=stand still

# ── carry versions ─────────────────────────────────────────────────
enum Carry { NONE, BUCKET_EMPTY, BUCKET_FULL, ROLLER }
# Animation names are  <idle|walk>_<down|left|right|up>[_<suffix>]
const CARRY_SUFFIX := ["", "bucket_empty", "bucket_full", "roller"]

enum Mode { STAND, ROUTE, TRANSIT, INSIDE }

## A one-way route (or walk_route) has just ended.
signal route_finished(route_name: String)
## She finished walking to a door and went in ("enter"), or walked back out ("leave").
signal transit_finished(kind: String, building_id: String)

const STOOP_ANIM := "stoop_up"     # one animation, no carry suffix: the bucket is drawn into it

# ── per-NPC settings (set in the Inspector) ────────────────────────
@export var npc_id: String = ""                   # must match GameState.NPCS, e.g. "naledi"
@export var dialog_timeline: String = ""          # Dialogic timeline name
@export var walk_speed: float = 30.0              # pixels per second
@export_enum("down", "left", "right", "up") var start_facing: String = "down"
@export var starting_carry: Carry = Carry.NONE    # what she carries each morning
@export var player_group: StringName = &"hope"    # group the player's body is in
@export var talk_delay: float = 0.3               # lets the player stop before dialog opens
## How close she must be to an item to pick it up.
@export var pickup_reach: float = 48.0
## Where a carried item is left, relative to the spot just outside a door.
@export var door_drop_offset: Vector2 = Vector2(16, 8)

# ── state ──────────────────────────────────────────────────────────
var _mode: int = Mode.STAND
var _carry: int = Carry.NONE
var _facing: String = "down"
var _dialog_open: bool = false
var _player_in_range: Node = null   # Hope, while she is inside the InteractionArea
var _talked_this_visit: bool = false
var _talk_block_printed: bool = false
const DEBUG_ROUTES := true          # prints the points of every door walk and walk_to; set false when done
const DEBUG_TALK := true            # prints why a conversation did or didn't start; set false when done

var _place: String = ""             # building she is inside ("" = outdoors)
var _route_name: String = ""        # outdoor route she is on ("" = none)
var _points: Array[Dictionary] = [] # the points she is walking through right now
var _route_mode: int = NpcRoute.Mode.ONCE
var _index: int = 0
var _dir: int = 1
var _pause_left: float = 0.0
var _transit_kind: String = ""      # "enter" or "leave"
var _transit_building: String = ""
var _held_item: Carryable = null

## While true, the clock and _choose_place()/_choose_route() leave her alone: a script
## (the daily-plan runner) moves her step by step. start_new_day() sets it back to false.
var directed: bool = false
## Goes up by one every morning. A plan runner remembers the value it started with and
## stops if it changes (so yesterday's plan can never act on today).
var day_token: int = 0

var _stooping: bool = false
var _pose_hold: bool = false        # holding a looping pose (e.g. working at the stall)
var _talk_locks: int = 0            # above 0 = the player can't start a conversation
var _meter: WaterDropMeter = null

var _home_pos: Vector2 = Vector2.ZERO
var _last_pos: Vector2 = Vector2.ZERO
var _stuck_time: float = 0.0
var _warned: Dictionary = {}

var _clock = null                   # GameClock autoload (if it exists)
var _buildings = null               # BuildingManager autoload (if it exists)
var _routes_root: Node = null

@onready var _sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var _area: Area2D = $InteractionArea


# ══════════════════════════════════════════════════════════════════
#  OVERRIDE THESE IN THE NPC'S OWN SCRIPT
# ══════════════════════════════════════════════════════════════════
func _choose_place() -> String:
	return ""          # "" = outdoors, otherwise a Building Id such as "naledi_homestead"


func _choose_route() -> String:
	return ""          # "" = stand still, otherwise the name of a node under Routes


func _plan_for_today() -> Array[Callable]:
	## Return a list of steps to run in order today, or [] to use the older
	## _choose_place()/_choose_route() clock schedule. Called ONCE each morning.
	return []


func _home_building() -> String:
	## The building she wakes up inside when she follows a plan.
	return ""


func _door_route_name(building_id: String) -> String:
	## The route walked between the door of a building and the outdoors (forwards to go in,
	## backwards to come out). Override to use a different name.
	return "%s_to_%s" % [npc_id, building_id]


# ── helpers for the NPC's own script ───────────────────────────────
func current_hour() -> float:
	if _clock != null:
		return _clock.hour
	return 12.0


func hour_between(start_hour: float, end_hour: float) -> bool:
	var h := current_hour()
	return h >= start_hour and h < end_hour


# ══════════════════════════════════════════════════════════════════
#  SETUP
# ══════════════════════════════════════════════════════════════════
func _ready() -> void:
	add_to_group("npc")
	add_to_group("npc_schedule")      # BuildingManager calls start_new_day() on this group
	_clock = get_node_or_null("/root/GameClock")
	_buildings = get_node_or_null("/root/BuildingManager")
	_facing = start_facing
	_carry = starting_carry
	_home_pos = global_position
	_last_pos = global_position

	_meter = WaterDropMeter.new()
	add_child(_meter)

	_area.body_entered.connect(_on_body_entered)
	_area.body_exited.connect(_on_body_exited)
	Dialogic.timeline_ended.connect(_on_dialog_ended)
	if _clock != null and _clock.has_signal("hour_changed"):
		_clock.hour_changed.connect(_on_hour_changed)

	_play_anim("idle")
	_first_day.call_deferred()        # decide what to do once the whole level exists


func _on_hour_changed(_hour: float) -> void:
	refresh()


func _first_day() -> void:
	## When the game starts there has been no morning rollover yet.
	if _plan_for_today().is_empty():
		refresh()
	else:
		start_new_day()                 # treat game start as the morning


# ══════════════════════════════════════════════════════════════════
#  DECIDING WHAT TO DO
#  Call refresh() any time something changes (the clock calls it for you).
# ══════════════════════════════════════════════════════════════════
func refresh() -> void:
	if directed:
		return                              # a script is in charge today
	if _mode == Mode.TRANSIT:
		return                          # finish walking to/from the door first

	var want_place := _choose_place()
	if want_place != _place:
		if _place != "":
			_leave_building()
			return
		if _start_walk_into(want_place):
			return
		# couldn't go in (door missing?) so carry on outdoors
	if _place != "":
		return                          # stays inside

	var want_route := _choose_route()
	if want_route == _route_name:
		return                          # already on the right route
	_start_route(want_route)


func start_new_day() -> void:
	## Called by BuildingManager every morning while the screen is black.
	## (level.gd resets all rollers and buckets separately, in level_reset().)
	day_token += 1
	_stooping = false
	_pose_hold = false
	_talk_locks = 0
	if _meter != null:
		_meter.cancel()
	_points.clear()
	_place = ""
	_route_name = ""
	_transit_building = ""
	_held_item = null
	_warned.clear()
	velocity = Vector2.ZERO
	global_position = _home_pos
	_carry = starting_carry
	_facing = start_facing
	_mode = Mode.STAND
	var plan := _plan_for_today()           # the ONE daily check: default routine or special day
	directed = not plan.is_empty()
	var want := _home_building() if directed else _choose_place()
	if want != "" and _buildings != null and _buildings.npc_enter(self, want):
		_place = want
		_mode = Mode.INSIDE
		_facing = "down"
	else:
		refresh()
	_play_anim("idle")
	if directed:
		_run_plan.call_deferred(plan, day_token)


func _run_plan(plan: Array[Callable], token: int) -> void:
	## Runs the day's steps one after another. A new morning (day_token changes)
	## ends yesterday's plan wherever it was.
	for step in plan:
		if day_token != token:
			return
		await step.call()


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


# ══════════════════════════════════════════════════════════════════
#  CARRYING
# ══════════════════════════════════════════════════════════════════
func set_carry(new_carry: int) -> void:
	## Switch animation set. Safe to call from cutscenes, quests, or PathPoints.
	_carry = new_carry
	_play_anim("idle")        # walking states replace this on the next frame


func get_carry() -> int:
	return _carry


func get_carried_item() -> Carryable:
	return _held_item


func on_carryable_reset(item) -> void:
	## The morning reset took the item she was holding.
	if item == _held_item:
		_held_item = null
		_carry = Carry.NONE
		_play_anim("idle")


func grab_item(item: Carryable) -> bool:
	## Picks up an item she is standing next to, however far its marker is. True if it worked.
	_pick_up_item(item, true)
	return _held_item == item and item != null


func fill_held_item() -> void:
	if _held_item != null and is_instance_valid(_held_item):
		_held_item.fill()
		set_carry(_held_item.carry_code())
	else:
		_warn_once("fill_" + name, "%s: asked to fill an item but she isn't holding anything." % name)


func empty_held_item() -> void:
	if _held_item != null and is_instance_valid(_held_item):
		_held_item.empty()
		set_carry(_held_item.carry_code())
	else:
		_warn_once("empty_" + name, "%s: asked to empty an item but she isn't holding anything." % name)


func _pick_up_item(item, ignore_reach: bool = false) -> void:
	if _held_item != null:
		_warn_once("hands_" + name, "%s: already holding something, so she can't pick up another item." % name)
		return
	if item == null or not is_instance_valid(item):
		_warn_once("noitem_" + name, "%s: a PathPoint says pick_up_item but no Item is assigned on it." % name)
		return
	if not ignore_reach and item.global_position.distance_to(global_position) > pickup_reach:
		_warn_once("far_" + name, "%s: the item isn't within reach (someone may have moved it)." % name)
		return
	if not item.pick_up(self):
		_warn_once("taken_" + name, "%s: the item is already being carried by someone else." % name)
		return
	_held_item = item
	set_carry(item.carry_code())


func _put_down_item(at: Vector2) -> void:
	if _held_item == null or not is_instance_valid(_held_item):
		_held_item = null
		_warn_once("nothing_" + name, "%s: a PathPoint says put_down_item but she isn't holding anything." % name)
		return
	_held_item.put_down(at)
	_held_item = null
	set_carry(Carry.NONE)


func _drop_item_outside(spot: Vector2) -> void:
	## She is about to go indoors: whatever she carries stays outside.
	if _held_item != null and is_instance_valid(_held_item):
		_held_item.put_down(spot)
	_held_item = null
	_carry = Carry.NONE


func _play_anim(type: String) -> void:
	if _stooping or _pose_hold:
		return                              # a held pose stays until it is released
	var base := "%s_%s" % [type, _facing]
	var suffix: String = CARRY_SUFFIX[_carry]
	var anim := base if suffix == "" else base + "_" + suffix
	if not _sprite.sprite_frames.has_animation(anim):
		if suffix != "":
			_warn_once("anim_" + anim, "%s: missing animation '%s', using '%s'" % [name, anim, base])
		anim = base
		if not _sprite.sprite_frames.has_animation(anim):
			return
	if _sprite.animation != anim:
		_sprite.play(anim)


# ══════════════════════════════════════════════════════════════════
#  PHYSICS LOOP
# ══════════════════════════════════════════════════════════════════
func _physics_process(delta: float) -> void:
	if _player_in_range != null and not _talked_this_visit:
		_try_talk()                         # Hope arrived while she was busy: talk as soon as she can
	if _stooping or _pose_hold:
		velocity = Vector2.ZERO
		return
	if _dialog_open:
		velocity = Vector2.ZERO
		_play_anim("idle")
		return

	match _mode:
		Mode.ROUTE:
			if _follow_points(delta):
				_mode = Mode.STAND          # a one-way route ended; she waits there
				_play_anim("idle")
				route_finished.emit(_route_name)
		Mode.TRANSIT:
			if _follow_points(delta):
				_finish_transit()
		_:
			pass                            # STAND and INSIDE: nothing to do


# ══════════════════════════════════════════════════════════════════
#  ROUTES
# ══════════════════════════════════════════════════════════════════
func _start_route(route_name: String) -> void:
	_route_name = route_name
	velocity = Vector2.ZERO
	if route_name == "":
		_mode = Mode.STAND
		_play_anim("idle")
		return

	var node := _find_route(route_name)
	if node == null:
		_warn_once("route_" + route_name, "%s: no route called '%s' under Routes in the level." % [name, route_name])
		_mode = Mode.STAND
		_play_anim("idle")
		return
	_points = _build_points(node, false)
	if _points.is_empty():
		_warn_once("empty_" + route_name, "%s: route '%s' has no Marker2D children." % [name, route_name])
		_mode = Mode.STAND
		_play_anim("idle")
		return

	_route_mode = NpcRoute.Mode.ONCE
	var route := node as NpcRoute
	if route != null:
		_route_mode = route.mode
		if route.carry_on_start > 0 and _held_item == null:
			set_carry(route.carry_on_start - 1)   # 0 = keep, 1 = none, 2 = empty, 3 = full
	if _points.size() == 1:
		_route_mode = NpcRoute.Mode.ONCE
	_begin_walk(Mode.ROUTE)


func _begin_walk(new_mode: int) -> void:
	_mode = new_mode
	_index = 0
	_dir = 1
	_pause_left = 0.0
	_stuck_time = 0.0
	_last_pos = global_position
	velocity = Vector2.ZERO


func _follow_points(delta: float) -> bool:
	## Walks the current points. Returns true when a one-way list has finished.
	if _points.is_empty():
		return true

	if _pause_left > 0.0:
		_pause_left -= delta
		_play_anim("idle")
		if _pause_left <= 0.0:
			return _advance_point()
		return false

	var point: Dictionary = _points[_index]
	var target: Vector2 = point["pos"]
	var to_target := target - global_position
	if to_target.length() <= maxf(2.0, walk_speed * delta * 1.5):
		velocity = Vector2.ZERO
		return _arrive(point)

	if absf(to_target.x) > absf(to_target.y):
		_facing = "right" if to_target.x > 0.0 else "left"
	else:
		_facing = "down" if to_target.y > 0.0 else "up"
	velocity = to_target.normalized() * walk_speed
	_play_anim("walk")
	move_and_slide()

	# If something blocks her for 3 seconds, hop to the point instead of freezing.
	if global_position.distance_to(_last_pos) < 0.05:
		_stuck_time += delta
		if _stuck_time > 3.0:
			global_position = target
			_stuck_time = 0.0
	else:
		_stuck_time = 0.0
	_last_pos = global_position
	return false


func _arrive(point: Dictionary) -> bool:
	_run_action(point)
	if point["face"] != "":
		_facing = point["face"]
	if point["pause"] > 0.0:
		_pause_left = point["pause"]
		_play_anim("idle")
		return false
	return _advance_point()


func _advance_point() -> bool:
	## Moves to the next point. Returns true if a one-way list just finished.
	var count := _points.size()
	if _route_mode == NpcRoute.Mode.PING_PONG and count > 1:
		if _index + _dir >= count or _index + _dir < 0:
			_dir = -_dir
		_index += _dir
		return false
	_index += 1
	if _index >= count:
		if _route_mode == NpcRoute.Mode.LOOP:
			_index = 0
			return false
		_index = count - 1
		return true
	return false


func _run_action(point: Dictionary) -> void:
	match point["action"]:
		"set_carry":
			set_carry(point["carry"])
		"pick_up_item", "pick_up_roller":          # old name still works
			_pick_up_item(point["item"])
		"put_down_item", "put_down_roller":
			_put_down_item(point["pos"] + point["drop_offset"])
		"fill_item":
			fill_held_item()
		"empty_item":
			empty_held_item()


func _build_points(route: Node, reverse: bool) -> Array[Dictionary]:
	## Turns the Marker2D children of a route node into a list of points.
	var pts: Array[Dictionary] = []
	if route == null:
		return pts
	for child in route.get_children():
		var node := child as Node2D
		if node == null:
			continue
		var point := {
			"pos": node.global_position, "pause": 0.0, "face": "",
			"action": "none", "carry": 0, "item": null, "drop_offset": Vector2.ZERO,
		}
		var pp := node as PathPoint
		if pp != null:
			point["pause"] = pp.pause_seconds
			point["face"] = "" if pp.face_after == "keep" else pp.face_after
			point["action"] = pp.action
			point["carry"] = pp.carry
			point["item"] = pp.item
			point["drop_offset"] = pp.drop_offset
		pts.append(point)
	if reverse:
		pts.reverse()
		for point in pts:               # a walk back through a doorway just walks
			point["pause"] = 0.0
			point["face"] = ""
			point["action"] = "none"
	return pts


func _find_route(route_name: String) -> Node:
	var root := _get_routes_root()
	if root == null or route_name == "":
		return null
	return root.get_node_or_null(route_name)    # "folder/route" paths work too


func _get_routes_root() -> Node:
	if _routes_root == null or not is_instance_valid(_routes_root):
		var scene := get_tree().current_scene
		if scene != null:
			_routes_root = scene.find_child("Routes", true, false)
	return _routes_root


# ══════════════════════════════════════════════════════════════════
#  SCRIPT-CONTROLLED ACTIONS  (used by the daily-plan runner)
#  These are for scripts that set  directed = true.  Use them with  await.
# ══════════════════════════════════════════════════════════════════
func walk_route(route_name: String, reverse: bool = false) -> void:
	## Walks a route once (backwards if reverse = true) and returns when she arrives.
	## Backwards walks ignore the pauses, facings and actions on the points.
	var node := _find_route(route_name)
	if node == null:
		_warn_once("route_" + route_name, "%s: no route called '%s' under Routes in the level." % [name, route_name])
		return
	var pts := _build_points(node, reverse)
	if pts.is_empty():
		_warn_once("empty_" + route_name, "%s: route '%s' has no Marker2D children." % [name, route_name])
		return
	_route_name = route_name
	_points = pts
	_route_mode = NpcRoute.Mode.ONCE
	_begin_walk(Mode.ROUTE)
	await route_finished


func route_start_position(route_name: String) -> Vector2:
	## The first point of a route, or Vector2.INF if the route is missing or empty.
	var pts := _build_points(_find_route(route_name), false)
	if pts.is_empty():
		return Vector2.INF
	return pts[0]["pos"]


func walk_to(target: Vector2) -> void:
	## Walks in a straight line to a spot and returns when she gets there.
	if target == Vector2.INF or global_position.distance_to(target) <= 3.0:
		return
	var pts: Array[Dictionary] = [{
		"pos": target, "pause": 0.0, "face": "",
		"action": "none", "carry": 0, "item": null, "drop_offset": Vector2.ZERO,
	}]
	_route_name = ""
	if DEBUG_ROUTES:
		print("%s: walk_to %s (straight line) from %s" % [name, target, global_position])
	_points = pts
	_route_mode = NpcRoute.Mode.ONCE
	_begin_walk(Mode.ROUTE)
	await route_finished


func _points_text(pts: Array) -> String:
	var parts: PackedStringArray = []
	for p in pts:
		parts.append(str(p["pos"]))
	return " -> ".join(parts)


func stoop(filling: bool, duration: float = -1.0) -> void:
	## Crouches with her back to the camera while the droplet meter runs, then stands.
	## filling = true: the droplet fills (at the spring).  false: it drains (at home).
	## The meter size follows what she carries: roller = large, anything else = small.
	## It does NOT change the water in her item: call fill_held_item() / empty_held_item()
	## afterwards. During the stoop the player cannot start a conversation with her.
	if _stooping:
		return
	while _dialog_open:
		await get_tree().process_frame      # never cut off a conversation
	_stooping = true
	lock_talk()
	velocity = Vector2.ZERO
	_facing = "up"
	if _sprite.sprite_frames.has_animation(STOOP_ANIM):
		_sprite.play(STOOP_ANIM)
	else:
		_warn_once("stoop_" + name, "%s: no '%s' animation in her SpriteFrames." % [name, STOOP_ANIM])
	var size := WaterDropMeter.Size.ROLLER if _carry == Carry.ROLLER else WaterDropMeter.Size.BUCKET
	await _meter.run(size, filling, duration)
	_stooping = false
	unlock_talk()
	_play_anim("idle")


func hold_pose(anim: String) -> void:
	## Plays a looping animation (e.g. working at the stall) until release_pose().
	velocity = Vector2.ZERO
	if _sprite.sprite_frames.has_animation(anim):
		_pose_hold = true
		_sprite.play(anim)
	else:
		_warn_once("pose_" + anim, "%s: no '%s' animation in her SpriteFrames, standing instead." % [name, anim])
		_play_anim("idle")


func release_pose() -> void:
	_pose_hold = false
	_play_anim("idle")


func leave_building() -> void:
	## Walks out of the building she is in, along her '<id>_to_<building>' route backwards,
	## and returns when she is outside.
	if _place == "":
		return
	_leave_building()
	if _mode == Mode.TRANSIT:
		await transit_finished


func enter_building(building_id: String) -> void:
	## Walks the '<id>_to_<building>' route to the door and goes in. Returns when she is inside.
	if _place == building_id:
		return
	if _start_walk_into(building_id):
		await transit_finished


func is_stooping() -> bool:
	return _stooping


func lock_talk() -> void:
	## Stops the player starting a conversation. Every lock_talk() needs an unlock_talk().
	_talk_locks += 1


func unlock_talk() -> void:
	_talk_locks = maxi(_talk_locks - 1, 0)


func can_talk() -> bool:
	return _talk_locks == 0


# ══════════════════════════════════════════════════════════════════
#  GOING INTO / OUT OF BUILDINGS  (needs BuildingManager)
# ══════════════════════════════════════════════════════════════════
func _start_walk_into(building_id: String) -> bool:
	if _buildings == null:
		return false
	var door = _buildings.get_door(building_id)
	if door == null or door.interior_scene == null:
		_warn_once("door_" + building_id, "%s: can't go into '%s'. Is its door placed with an Interior Scene filled in?" % [name, building_id])
		return false
	var pts := _build_points(_find_route(_door_route_name(building_id)), false)
	pts.append({
		"pos": door.get_exit_position(), "pause": 0.0, "face": "",
		"action": "none", "carry": 0, "item": null, "drop_offset": Vector2.ZERO,
	})
	_points = pts
	_route_mode = NpcRoute.Mode.ONCE
	_transit_kind = "enter"
	_transit_building = building_id
	_begin_walk(Mode.TRANSIT)
	return true


func _leave_building() -> void:
	var id := _place
	_place = ""
	_route_name = ""
	if _buildings == null or not _buildings.npc_exit(self, id):
		global_position = _home_pos
		_mode = Mode.STAND
		refresh()
		return
	var pts := _build_points(_find_route(_door_route_name(id)), true)
	if pts.is_empty():
		_warn_once("leave_" + id, "%s: no points in route '%s', so she steps out and stops at the door." % [name, _door_route_name(id)])
		_mode = Mode.STAND
		refresh()
		return
	if DEBUG_ROUTES:
		print("%s: leaving %s, walking %d points in this order: %s" % [name, id, pts.size(), _points_text(pts)])
	_points = pts
	_route_mode = NpcRoute.Mode.ONCE
	_transit_kind = "leave"
	_transit_building = id
	_begin_walk(Mode.TRANSIT)


func _finish_transit() -> void:
	velocity = Vector2.ZERO
	_route_name = ""
	if _transit_kind == "enter" and (directed or _choose_place() == _transit_building):
		var spot := global_position + door_drop_offset
		var door = _buildings.get_door(_transit_building) if _buildings != null else null
		if door != null:
			spot = door.get_exit_position() + door_drop_offset
		if _buildings != null and _buildings.npc_enter(self, _transit_building):
			_drop_item_outside(spot)    # the roller or bucket stays outside the door
			_place = _transit_building
			_mode = Mode.INSIDE
			_facing = "down"
			_play_anim("idle")
		else:
			_mode = Mode.STAND
			_play_anim("idle")
	else:
		# Finished walking back out, or the schedule changed while she was walking
		# to the door (so there is no point going in just to come straight out).
		_mode = Mode.STAND
		_play_anim("idle")
	transit_finished.emit(_transit_kind, _transit_building)
	_transit_building = ""
	refresh()                           # the clock may have moved on while she walked


# ══════════════════════════════════════════════════════════════════
#  DIALOG
# ══════════════════════════════════════════════════════════════════
func _on_body_entered(body: Node) -> void:
	if not body.is_in_group(player_group):
		return
	_player_in_range = body
	_talked_this_visit = false              # a new visit: she may talk once
	_talk_block_printed = false
	if DEBUG_TALK:
		print("%s: Hope came within talking range." % name)
	_try_talk()


func _on_body_exited(body: Node) -> void:
	if body == _player_in_range:
		_player_in_range = null
		_talked_this_visit = false


func _try_talk() -> void:
	## Starts the conversation if she is free. If she is busy (stooping, locked, already
	## talking) it is tried again every physics frame until Hope leaves her range.
	if _player_in_range == null or _talked_this_visit:
		return
	if _talk_locks > 0 and not _stooping:
		push_warning("%s: a talk lock was left on (%d). Clearing it." % [name, _talk_locks])
		_talk_locks = 0                     # only stoop() uses locks, so this is a leak
	if _dialog_open or _talk_locks > 0 or _stooping:
		if DEBUG_TALK and not _talk_block_printed:
			_talk_block_printed = true
			print("%s: can't talk yet (dialog_open=%s, locks=%d, stooping=%s). Will retry." % [name, _dialog_open, _talk_locks, _stooping])
		return
	if dialog_timeline == "":
		push_warning("%s: no dialog_timeline set, so there is nothing to start." % name)
		_talked_this_visit = true
		return
	_talked_this_visit = true
	_dialog_open = true
	velocity = Vector2.ZERO
	_play_anim("idle")
	if DEBUG_TALK:
		print("%s: starting timeline '%s'." % [name, dialog_timeline])
	await get_tree().create_timer(talk_delay).timeout
	Dialogic.start(dialog_timeline)


func _on_dialog_ended() -> void:
	_dialog_open = false      # she carries on exactly where she stopped


func _warn_once(key: String, message: String) -> void:
	if not _warned.has(key):
		_warned[key] = true
		push_warning(message)
