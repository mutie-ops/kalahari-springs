extends Area2D
## The spring basin. Hope fills her roller here: she crouches (back to the camera), the
## large droplet meter fills bottom to top, then the roller's water goes up.
## (NPCs don't use this script: Naledi's routine fills her bucket with stoop()
## and fill_held_item(), see npc_base.gd.)

@export var fill_amount: float = 90.0

var _busy: bool = false


func _process(_delta: float) -> void:
	if DebugPanel.is_open or _busy or not Input.is_action_just_pressed("water_action"):
		return
	for body in get_overlapping_bodies():
		if not body.is_in_group("player"):
			continue
		if not body.has_hippo_roller:
			print("Spring: Hope needs her roller to fill it.")
			return
		_fill(body)
		return


func _fill(player: Node) -> void:
	var item = player.get_carried_item() if player.has_method("get_carried_item") else null
	if item != null and item.is_full():
		print("Spring: the roller is already full.")
		return
	_busy = true
	if player.has_method("stoop"):
		await player.stoop(true)
	if player.has_method("add_water"):
		player.add_water(fill_amount)
	_busy = false
