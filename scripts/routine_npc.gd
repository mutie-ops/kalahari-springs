class_name RoutineNpc
extends NpcBase
## Reusable daily-routine STEPS for NPCs who live in a household and fetch its water.
## A character script (e.g. naledi_npc.gd) extends this and returns a list of steps
## from _plan_for_today(). The list is chosen once each morning; the steps then run in
## order. A special day just returns a different list, built from the same steps.
##
## EVERY step can be used with  await  and gives up quietly if a new morning arrives.
##
## Steps:
##   step_wait_until(hour)     stay where she is until the clock reaches that hour
##   step_leave_home           walk out of the house to the water-bucket cluster
##   step_fetch_water          check the household, fetch trips until it has enough
##   step_walk_to_work         cluster -> work place
##   step_work_until(hour)     stand at the work place looping the work animation until that hour
##   step_patrol_until(hour)   walk a closed circuit of the work place (stall to stall), lap after
##                             lap, until that hour. She finishes the lap she is on first.
##   step_go_home              work place -> cluster -> inside the house
##
## ROUTES (Node2D with Marker2D children, under "Routes" in the level):
##   <npc_id>_to_<home_building>   cluster -> front door. Plain points, no actions.
##                                 She uses it forwards to go in and backwards to come out.
##   <npc_id>_cluster_to_basin     cluster -> spring basin
##   <npc_id>_cluster_to_market    cluster -> the FIRST stall of the circuit
##   <npc_id>_stall_to_stall       closed circuit: starts and ends at the first stall, with a pause
##                                 at each stall (only for step_patrol_until)
## All of them start at the cluster, at the spot where she stands to check the buckets.

@export_group("Home and household")
## Building Id of her home, e.g. naledi_homestead. She wakes up inside it.
@export var home_building: String = ""
## Which household's water she fetches. Blank = the same as her home building.
@export var household_id: String = ""
## The bucket or roller she fetches with (drag it from the level).
@export var container: Carryable

@export_group("Hours")
@export var wake_hour: float = 8.0
## She won't START a fetch trip after this hour (a trip she has started always finishes).
@export var fetch_cutoff_hour: float = 15.0
@export var work_end_hour: float = 19.0

@export_group("Routes")
## Blank = "<npc_id>_to_<home_building>"
@export var cluster_to_home: String = ""
## Blank = "<npc_id>_cluster_to_basin"
@export var route_to_spring: String = ""
## Blank = "<npc_id>_cluster_to_market"
@export var route_to_work: String = ""
## Blank = "<npc_id>_stall_to_stall"
@export var route_patrol: String = ""

@export_group("Timing and animation")
## Seconds she stands at the cluster looking over the buckets before she decides to fetch.
@export var check_pause: float = 3.0
## Seconds she looks over the buckets again after emptying a bucket into the household.
@export var recheck_pause: float = 1.0
## Seconds she stands with the full bucket before walking home.
@export var full_pause: float = 1.0
## Looping animation in her SpriteFrames for working at the stall.
@export var work_anim: String = "work"


func _home_building() -> String:
	return home_building


func _door_route_name(building_id: String) -> String:
	if cluster_to_home != "" and building_id == home_building:
		return cluster_to_home
	return super(building_id)


# ── helpers ────────────────────────────────────────────────────────
func _household() -> HouseholdWater:
	var id := household_id if household_id != "" else home_building
	return HouseholdWater.find_by_id(get_tree(), id)


func _spring_route() -> String:
	return route_to_spring if route_to_spring != "" else "%s_cluster_to_basin" % npc_id


func _work_route() -> String:
	return route_to_work if route_to_work != "" else "%s_cluster_to_market" % npc_id


# ── steps ──────────────────────────────────────────────────────────
func step_wait_until(hour: float) -> void:
	var t := day_token
	while current_hour() < hour:
		if _clock == null:
			return
		await _clock.hour_changed
		if day_token != t:
			return


func step_leave_home() -> void:
	await leave_building()


func step_fetch_water() -> void:
	## At the cluster: check the household's water. While it is short (and it is early
	## enough, and the trip limit isn't reached): pick up the container, walk to the
	## spring, fill, pause, walk back, empty into the household, put the container down.
	var t := day_token
	var hw := _household()
	if hw == null or container == null:
		_warn_once("fetch_setup_" + name, "%s: step_fetch_water needs a HouseholdWater for '%s' and a Container." % [name, household_id if household_id != "" else home_building])
		return
	await _fetch_water_trips(hw, t)
	hw.release_visit(self)        # however the trips ended, she is no longer "at" the cluster


func _fetch_water_trips(hw: HouseholdWater, t: int) -> void:
	# She must be standing at the cluster (the first point of the spring route) before she
	# looks over the buckets, so any walk from the stoop happens here, empty-handed.
	await walk_to(route_start_position(_spring_route()))
	if day_token != t:
		return
	hw.claim_visit(self)          # status label up while she is at the cluster
	await _wait(check_pause)
	if day_token != t:
		return
	while hw.needs_water() and hw.can_start_trip() and current_hour() < fetch_cutoff_hour:
		hw.record_trip()
		if not grab_item(container):
			_warn_once("fetch_hands_" + name, "%s: couldn't pick up her container (already carried by someone?)." % name)
			return
		hw.release_visit(self)    # she walks away from the cluster with the container
		await walk_route(_spring_route())
		if day_token != t:
			return
		await stoop(true)
		if day_token != t:
			return
		fill_held_item()
		await _wait(full_pause)
		if day_token != t:
			return
		await walk_route(_spring_route(), true)
		if day_token != t:
			return
		hw.claim_visit(self)      # back at the cluster to unload
		await stoop(false)
		if day_token != t:
			return
		var accepted := hw.deliver(container.water)
		empty_held_item()
		_put_down_item(hw.bucket_spot_position())
		await _wait(recheck_pause)
		if day_token != t:
			return
		if accepted <= 0.0:
			break                           # nothing more fits; avoid walking forever


func step_walk_to_work() -> void:
	await walk_route(_work_route())


func step_work_until(hour: float) -> void:
	var t := day_token
	hold_pose(work_anim)
	await step_wait_until(hour)
	if day_token != t:
		return
	release_pose()


func step_patrol_until(hour: float) -> void:
	## Walks the circuit again and again until the hour. She ends each lap back at the first
	## stall, which is where the cluster_to_market route ended, so step_go_home works.
	var t := day_token
	var route := route_patrol if route_patrol != "" else "%s_stall_to_stall" % npc_id
	if _find_route(route) == null:
		_warn_once("patrol_" + route, "%s: no route called '%s', so she just waits at the first stall." % [name, route])
		await step_wait_until(hour)
		return
	if DEBUG_ROUTES:
		print("%s: patrolling '%s' until %s" % [name, route, hour])
	while current_hour() < hour:
		await walk_route(route)
		if day_token != t:
			return
		await get_tree().process_frame      # never loop without yielding, even on an empty route


func step_go_home() -> void:
	var t := day_token
	await walk_route(_work_route(), true)
	if day_token != t:
		return
	await enter_building(home_building)
