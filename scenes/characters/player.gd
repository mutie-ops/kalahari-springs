extends CharacterBody2D

var direction: Vector2
var last_direction: Vector2 = Vector2.DOWN

@onready var nav_agent: NavigationAgent2D = get_node_or_null("NavigationAgent2D")
@export var mouse_look_radius: float = 48.0
@export var face_mouse_while_walking: bool = false

var target_position: Vector2 = Vector2.ZERO
var is_navigating: bool = false
var is_holding_mouse: bool = false
var facing_direction: Vector2 = Vector2.DOWN

var speed := 50
var can_move: bool = true
var frozen: bool = false   # set by BuildingManager during fades
@onready var move_state_machine = $Animation/AnimationTree.get("parameters/MoveStateMachine/playback")
@onready var tool_state_machine = $Animation/AnimationTree.get("parameters/ToolStateMachine/playback")
var current_tool: Enum.Tool = Enum.Tool.AXE
var current_seed: Enum.Seed
var current_state: Enum.State
var current_style: Enum.Style
var current_style_index: int
var current_machine: Enum.Machine
var current_machine_index: int
@onready var tool_sounds = {
	Enum.Tool.AXE: $Sounds/Axe,
	Enum.Tool.SWORD: $Sounds/Axe,
	Enum.Tool.FISH: $Sounds/Fish,
	Enum.Tool.HOE: $Sounds/Hoe,
	Enum.Tool.SEED: $Sounds/Seed,
	Enum.Tool.WATER: $Sounds/Water,
}

var has_hippo_roller: bool = false
# True while Hope is crouched at the spring (or a household cluster) with the droplet meter running.
var stooping: bool = false
var _meter: WaterDropMeter = null
# NEW: the roller (or other item) Hope is carrying. Its water lives ON the item,
# so current_water / max_water below are just a copy of it for the HUD.
var held_item: Carryable = null

var max_water: float = 90.0
var current_water: float = 0.0

var hippo_roller_scene = preload("res://scenes/objects/hippo_roller.tscn") # Make sure this path is correct!
var hippo_roller_item_data := {
	"name": "Hippo Roller",
	"amount": 1,
	"category": "Quest Items",
	"description": "A barrel used to carry water efficiently.",
	"icon": "res://resources/HippoRoller.tres" # Make sure this points to your icon!
}

signal tool_use(tool: Enum.Tool, pos: Vector2)

signal diagnose
signal day_change
signal build(current_machine: Enum.Machine)
signal machine_change(current_machine: Enum.Machine)
signal close_shop
signal hippo_roller_equipped
signal hippo_roller_dropped
signal water_updated(new_amount: float)


func _ready() -> void:
	add_to_group("player")
	_meter = WaterDropMeter.new()
	add_child(_meter)
	if nav_agent == null:
		push_warning("Player: No NavigationAgent2D child found! Falling back to straight-line mouse movement.")
	# If we just loaded a game, apply the pending data
	if not SaveManager.pending_player_data.is_empty():
		var d: Dictionary = SaveManager.pending_player_data
		load_from_dict(d)
		if d.has("pos_x") and d.has("pos_y"):
			global_position = Vector2(d["pos_x"], d["pos_y"])
		SaveManager.pending_player_data = {}


#Saving Player information
func get_save_dict() -> Dictionary:
	var pos := global_position
	# Never save a position inside a parked interior (x ≈ 20000); use the home door instead.
	if pos.x >= BuildingManager.INTERIOR_ORIGIN_X - 1000.0:
		var door = BuildingManager.get_door(BuildingManager.HOME_BUILDING_ID)
		if door != null:
			pos = door.get_exit_position()
	return {
		"pos_x": pos.x,
		"pos_y": pos.y,
		"has_hippo_roller": has_hippo_roller,
		"current_water": current_water,
		"held_item_id": held_item.item_id if held_item != null else ""
	}


#Loading saved player information
func load_from_dict(data: Dictionary) -> void:
	# Position will be applied by the SaveManager/Scene Load, but we handle state here
	var saved_water: float = data.get("current_water", 0.0)
	if data.get("has_hippo_roller", false):
		# Wait one moment so every roller in the level exists, then pick one up
		_restore_held_roller.call_deferred(saved_water, str(data.get("held_item_id", "")))
	else:
		current_water = 0.0
		water_updated.emit(current_water)


func _input(event: InputEvent) -> void:
	# Release hold-to-follow whenever left mouse / touch lifts
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		is_holding_mouse = false
		return

	# Block click-to-move whenever frozen, locked, stooping, OR in a conversation!
	if frozen or not can_move or stooping or _is_dialog_active():
		return
	if current_state != Enum.State.DEFAULT and current_state != Enum.State.BUILDING:
		return

	# Only face the cursor when standing still AND cursor is within mouse_look_radius (48px)
	if event is InputEventMouseMotion and direction == Vector2.ZERO and not is_navigating:
		var to_mouse := get_global_mouse_position() - global_position
		var dist_sq := to_mouse.length_squared()
		if dist_sq > 4.0 and dist_sq <= (mouse_look_radius * mouse_look_radius):
			facing_direction = to_mouse.normalized()

	# Click or touch to pathfind
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var hovered_ui := get_viewport().gui_get_hovered_control()
		if hovered_ui is BaseButton or hovered_ui is Range or hovered_ui is LineEdit or hovered_ui is ItemList:
			return

		is_holding_mouse = true
		_set_navigation_target(get_global_mouse_position())
		
		
func _set_navigation_target(target_pos: Vector2) -> void:
	target_position = target_pos
	if nav_agent != null:
		nav_agent.target_position = target_pos
	is_navigating = true
	var to_target := target_pos - global_position
	if to_target.length_squared() > 4.0:
		facing_direction = to_target.normalized()


func _physics_process(_delta: float) -> void:
	if frozen or _is_dialog_active():
		velocity = Vector2.ZERO
		direction = Vector2.ZERO
		is_navigating = false
		is_holding_mouse = false
		$Sounds/StepTimer.stop()
		move_state_machine.travel('RollerIdle' if has_hippo_roller else 'Idle')
		return

	# Continuously update target while holding mouse button / finger down
	if is_holding_mouse and can_move and not stooping and (current_state == Enum.State.DEFAULT or current_state == Enum.State.BUILDING):
		var mouse_pos := get_global_mouse_position()
		if target_position.distance_to(mouse_pos) > 6.0:
			_set_navigation_target(mouse_pos)

	match current_state:
		Enum.State.DEFAULT:
			if can_move and not stooping:
				get_basic_input()
				move()
				animate()
		Enum.State.FISHING:
			get_fishing_input()
		Enum.State.BUILDING:
			get_building_input()
			move()
			animate()
		Enum.State.SHOP:
			get_shopping_input()

	if direction != Vector2.ZERO:
		facing_direction = direction.normalized()

	if facing_direction != Vector2.ZERO:
		last_direction = facing_direction
		if abs(facing_direction.x) >= abs(facing_direction.y):
			$RayCast2D.target_position = Vector2(sign(facing_direction.x), 0) * 20
		else:
			$RayCast2D.target_position = Vector2(0, sign(facing_direction.y)) * 20

	if direction != Vector2.ZERO:
		if not $Sounds/StepTimer.time_left:
			$Sounds/StepTimer.start()
	else:
		$Sounds/StepTimer.stop()
		
func _is_dialog_active() -> bool:
	# Checks Dialogic 2 autoload safely (plus any custom dialog_ui group if you use one)
	if Engine.has_singleton("Dialogic") or get_node_or_null("/root/Dialogic") != null:
		var dialogic = get_node("/root/Dialogic")
		if dialogic.get("current_timeline") != null:
			return true
	var custom_dialog = get_tree().get_first_node_in_group("dialog_ui")
	if custom_dialog != null and custom_dialog.visible:
		return true
	return false

func get_basic_input():
	if Input.is_action_just_pressed("tool_forward") or Input.is_action_just_pressed("tool_backward"):
		var dir = Input.get_axis("tool_backward", "tool_forward")
		current_tool = posmod(current_tool + int(dir), Enum.Tool.size()) as Enum.Tool
		$ToolUI.reveal(true)
		get_tree().get_first_node_in_group("ResourceUI").visible = current_tool == Enum.Tool.SEED
	
	if Input.is_action_just_pressed("seed_forward"):
		current_seed = posmod(current_seed + 1, Enum.Seed.size()) as Enum.Seed
		$ToolUI.reveal(false)
	
	if Input.is_action_just_pressed("action"):
		if not $RayCast2D.get_collider():
			tool_state_machine.travel(Data.TOOL_STATE_ANIMATIONS[current_tool])
			$Animation/AnimationTree.set("parameters/ToolOneShot/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)
		else:
			$RayCast2D.get_collider().interact(self)
	
	if Input.is_action_just_pressed("diagnose"):
		diagnose.emit()

	if Input.is_action_just_pressed("style_toggle"):
		current_style_index = posmod(current_style_index + 1, Data.unlocked_styles.size())
		current_style = Data.unlocked_styles[current_style_index] as Enum.Style
		$Sprite2D.texture = Data.PLAYER_SKINS[current_style]

	if Input.is_action_just_pressed("build"):
		current_state = Enum.State.BUILDING
		current_machine = Data.unlocked_machines[current_machine_index] as Enum.Machine
		
	if Input.is_action_just_pressed("drop_item") and has_hippo_roller:
		drop_hippo_roller()


func get_fishing_input():
	if Input.is_action_just_pressed("action"):
		$FishingGame.action()


func get_building_input():
	if Input.is_action_just_pressed("build"):
		current_state = Enum.State.DEFAULT
	
	if Input.is_action_just_pressed("tool_forward") or Input.is_action_just_pressed("tool_backward"):
		var dir = Input.get_axis("tool_backward", "tool_forward")
		current_machine_index = posmod(current_machine_index + int(dir), Data.unlocked_machines.size())
		current_machine = Data.unlocked_machines[current_machine_index] as Enum.Machine
		machine_change.emit(current_machine)

	if Input.is_action_just_pressed("action"):
		build.emit(current_machine)


func get_shopping_input():
	if Input.is_action_just_pressed("ui_cancel"):
		close_shop.emit()
		get_tree().get_first_node_in_group("ResourceUI").hide()


func move() -> void:
	var input_dir := Input.get_vector("left", "right", "up", "down")
	
	# 1. Keyboard / Virtual Joystick takes priority and cancels mouse pathfinding
	if input_dir != Vector2.ZERO:
		is_navigating = false
		is_holding_mouse = false
		direction = input_dir
	
	# 2. Pathfind using NavigationAgent2D if present and on a baked nav mesh
	elif is_navigating and nav_agent != null:
		if not nav_agent.is_navigation_finished():
			var next_path_pos: Vector2 = nav_agent.get_next_path_position()
			direction = global_position.direction_to(next_path_pos)
		else:
			is_navigating = false
			direction = Vector2.ZERO

	# 3. Fallback straight-line movement if NavigationAgent2D hasn't been added yet
	elif is_navigating and nav_agent == null:
		if global_position.distance_to(target_position) > 4.0:
			direction = global_position.direction_to(target_position)
		else:
			is_navigating = false
			direction = Vector2.ZERO
	
	# 4. No input and no target
	else:
		direction = Vector2.ZERO

	velocity = direction * speed
	var prev_pos := global_position
	move_and_slide()

	# Fallback wall-stop if not using a baked nav mesh or inside an unbaked interior
	if is_navigating and not is_holding_mouse and global_position.distance_to(prev_pos) < 0.1:
		if get_slide_collision_count() > 0 and (nav_agent == null or not nav_agent.is_target_reachable()):
			is_navigating = false
			direction = Vector2.ZERO


func animate() -> void:
	if facing_direction != Vector2.ZERO:
		var direction_animation := Vector2(round(facing_direction.x), round(facing_direction.y))
		if direction_animation == Vector2.ZERO:
			direction_animation = Vector2(0, 1)
		$Animation/AnimationTree.set("parameters/MoveStateMachine/Idle/blend_position", direction_animation)
		$Animation/AnimationTree.set("parameters/MoveStateMachine/Walk/blend_position", direction_animation)
		$Animation/AnimationTree.set("parameters/FishBlendSpace2D/blend_position", direction_animation)
		
		if has_hippo_roller:
			$Animation/AnimationTree.set("parameters/MoveStateMachine/RollerIdle/blend_position", direction_animation)
			$Animation/AnimationTree.set("parameters/MoveStateMachine/RollerWalk/blend_position", direction_animation)

		for animation in Data.TOOL_STATE_ANIMATIONS.values():
			var animation_name: String = "parameters/ToolStateMachine/" + animation + "/blend_position"
			$Animation/AnimationTree.set(animation_name, direction_animation)

	if direction != Vector2.ZERO:
		move_state_machine.travel('RollerWalk' if has_hippo_roller else 'Walk')
	else:
		move_state_machine.travel('RollerIdle' if has_hippo_roller else 'Idle')


func start_fishing():
	is_navigating = false
	is_holding_mouse = false
	$FishingGame.reveal()
	current_state = Enum.State.FISHING
	$Animation/AnimationTree.set("parameters/FishBlend/blend_amount", 1)


func _on_step_timer_timeout() -> void:
	$Sounds/Step.play()


func stop_fishing():
	can_move = true
	current_state = Enum.State.DEFAULT
	$Animation/AnimationTree.set("parameters/FishBlend/blend_amount", 0)


func tool_use_emit():
	tool_use.emit(current_tool, position + last_direction * 16 + Vector2(0,4))
	tool_sounds[current_tool].play()


func _on_animation_tree_animation_started(_anim_name: StringName) -> void:
	can_move = false
	is_navigating = false


func _on_animation_tree_animation_finished(_anim_name: StringName) -> void:
	can_move = true


func day_change_emit():
	day_change.emit()


func get_machine_coord() -> Vector2i:
	var pos = position + last_direction * 20 + Vector2(0,8)
	var coord = Vector2i(pos.x / Data.TILE_SIZE, pos.y / Data.TILE_SIZE)
	coord.x += -1 if pos.x < 0 else 0
	coord.y += -1 if pos.y < 0 else 0
	return coord * Data.TILE_SIZE + Vector2i(8,8)


# =====================================================================
#  CARRYING A HIPPO ROLLER
# =====================================================================

func can_carry_item() -> bool:
	return held_item == null and not has_hippo_roller


func get_carried_item() -> Carryable:
	return held_item


func equip_carryable(item: Carryable) -> void:
	held_item = item
	max_water = item.capacity
	current_water = item.water
	if not item.water_changed.is_connected(_on_held_item_water_changed):
		item.water_changed.connect(_on_held_item_water_changed)
	equip_hippo_roller()
	water_updated.emit(current_water)


func release_carried_item(at: Vector2) -> void:
	if held_item == null:
		return
	var item := held_item
	_forget_held_item()
	item.put_down(at)
	_clear_roller_state()


func on_carryable_reset(item) -> void:
	if item == held_item:
		_forget_held_item()
		_clear_roller_state()


func _forget_held_item() -> void:
	if held_item != null and is_instance_valid(held_item):
		if held_item.water_changed.is_connected(_on_held_item_water_changed):
			held_item.water_changed.disconnect(_on_held_item_water_changed)
	held_item = null


func _on_held_item_water_changed(amount: float) -> void:
	current_water = amount
	water_updated.emit(amount)


func _clear_roller_state() -> void:
	has_hippo_roller = false
	hippo_roller_dropped.emit()
	
	var menu = get_tree().get_first_node_in_group("GameMenu")
	if menu != null:
		if menu.has_method("remove_item"):
			menu.remove_item("Hippo Roller")
	
	current_water = 0.0
	water_updated.emit(current_water)


func _restore_held_roller(saved_water: float, wanted_id: String = "") -> void:
	for item in get_tree().get_nodes_in_group("carryable"):
		var roller := item as HippoRoller
		if roller == null or roller.is_carried:
			continue
		if wanted_id != "" and roller.item_id != wanted_id:
			continue
		if roller.pick_up(self):
			roller.set_water(saved_water)
			equip_carryable(roller)
			return
	push_warning("Saved game says Hope held a hippo roller, but there is no free roller in the level.")
	equip_hippo_roller()
	current_water = saved_water
	water_updated.emit(current_water)


func _set_roller_blend_positions() -> void:
	var p := Vector2(round(last_direction.x), round(last_direction.y))
	if p == Vector2.ZERO:
		p = Vector2(0, 1)
	$Animation/AnimationTree.set("parameters/MoveStateMachine/RollerIdle/blend_position", p)
	$Animation/AnimationTree.set("parameters/MoveStateMachine/RollerWalk/blend_position", p)


func equip_hippo_roller() -> void:
	has_hippo_roller = true
	_set_roller_blend_positions()
	hippo_roller_equipped.emit()
	
	var menu = get_tree().get_first_node_in_group("GameMenu")
	if menu != null:
		if menu.has_method("add_item"):
			menu.add_item(hippo_roller_item_data)


func drop_hippo_roller() -> void:
	if held_item != null:
		release_carried_item(position + last_direction * 20)
		return
	
	_clear_roller_state()
	var dropped_roller = hippo_roller_scene.instantiate()
	dropped_roller.global_position = position + last_direction * 20 
	get_parent().add_child(dropped_roller)


func stoop(filling: bool, duration: float = -1.0) -> void:
	if stooping or frozen:
		return
	var anims: AnimationPlayer = $Animation/AnimationPlayer
	var tree: AnimationTree = $Animation/AnimationTree
	if not anims.has_animation("stoop_up"):
		push_warning("Player: no 'stoop_up' animation in the AnimationPlayer.")
		return
	stooping = true
	is_navigating = false
	is_holding_mouse = false
	direction = Vector2.ZERO
	velocity = Vector2.ZERO
	tree.active = false
	anims.play("stoop_up")
	await _meter.run(WaterDropMeter.Size.ROLLER, filling, duration)
	anims.stop()
	tree.active = true
	stooping = false
	move_state_machine.travel("RollerIdle" if has_hippo_roller else "Idle")


func add_water(amount: float) -> void:
	if held_item != null:
		held_item.add_water(amount)
		print("DEBUG: Filled from water source! Current level: ", current_water)
	elif has_hippo_roller:
		current_water = clampf(current_water + amount, 0.0, max_water)
		water_updated.emit(current_water)
		print("DEBUG: Filled from water source! Current level: ", current_water)


func pour_water(amount: float) -> void:
	if held_item != null:
		held_item.remove_water(amount)
		print("DEBUG: Poured water! Current water: ", current_water)
	elif has_hippo_roller:
		current_water = clampf(current_water - amount, 0.0, max_water)
		water_updated.emit(current_water)
		print("DEBUG: Poured water! Current water: ", current_water)
