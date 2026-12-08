extends RoutineNpc
## Naledi's own rules. The walking, stooping, fetching and working are all in
## routine_npc.gd and npc_base.gd; this file only decides WHICH steps she does today.
##
## Inspector settings on her scene:
##   npc_id = naledi            dialog_timeline = naledi_router
##   home_building = naledi_homestead
##   container = (the BucketNaledi node in the level)
##   starting_carry = None      (she picks up her bucket herself)


func _plan_for_today() -> Array[Callable]:
	## The ONE check each morning: special day, or the ordinary routine?
	var special := _special_plan()
	if not special.is_empty():
		return special
	return _default_plan()


func _default_plan() -> Array[Callable]:
	var plan: Array[Callable] = [
		step_wait_until.bind(wake_hour),
		step_leave_home,
		step_fetch_water,
		step_walk_to_work,
		step_patrol_until.bind(work_end_hour),     # or step_work_until for a stationary job
		step_go_home,
	]
	return plan


func _special_plan() -> Array[Callable]:
	## Return a list built from the same steps on a special day, e.g. a day that still
	## starts with water but then goes somewhere else:
	##   if <it is a special day>:
	##       var plan: Array[Callable] = [
	##           step_wait_until.bind(8.0), step_leave_home, step_fetch_water,
	##           step_go_to_the_gathering_tree, ...]
	##       return plan
	return []
