extends Node2D

## Interior — attach to the root of every interior scene.

@export var fixed_camera: bool = true

## true  = the room stays still and Hope walks around it (Stardew style).

## false = the camera follows Hope instead (use for rooms bigger than the screen).

	
const NAV_GROUP := &"interior_nav_source"
const NAV_AGENT_RADIUS := 5.0

var nav_region: NavigationRegion2D

func _ready() -> void:
	$ExitArea.collision_layer = 0
	$ExitArea.collision_mask = 2
	$ExitArea.body_entered.connect(_on_exit_area_body_entered)
	_build_navigation()


func _build_navigation() -> void:
	## Builds a walkable area from the Floor polygon, minus walls and furniture.
	var floor_node := get_node_or_null("Floor") as Polygon2D
	if floor_node == null or floor_node.polygon.size() < 3:
		push_warning("Interior '%s': Floor has no polygon, so there is no touch navigation." % name)
		return

	# Floor points in this scene's local space (Floor has its own scale/position)
	var outline := PackedVector2Array()
	for p in floor_node.polygon:
		outline.append(floor_node.transform * p)

	# Walls and any StaticBody2D furniture become obstacles
	for child in get_children():
		if child is TileMapLayer or child is StaticBody2D:
			child.add_to_group(NAV_GROUP)

	var poly := NavigationPolygon.new()
	poly.agent_radius = NAV_AGENT_RADIUS
	poly.parsed_geometry_type = NavigationPolygon.PARSED_GEOMETRY_STATIC_COLLIDERS
	poly.source_geometry_mode = NavigationPolygon.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
	poly.source_geometry_group_name = NAV_GROUP
	poly.add_outline(outline)

	var source := NavigationMeshSourceGeometryData2D.new()
	NavigationServer2D.parse_source_geometry_data(poly, source, self)
	NavigationServer2D.bake_from_source_geometry_data(poly, source)

	if nav_region:
		nav_region.queue_free()
	nav_region = NavigationRegion2D.new()
	nav_region.name = "NavigationRegion2D"
	nav_region.navigation_polygon = poly
	add_child(nav_region)


func _on_exit_area_body_entered(body: Node2D) -> void:

	if body.is_in_group("player"):

		BuildingManager.exit_building()


func get_entry_position() -> Vector2:

	return $EntryPoint.global_position


func get_camera_position() -> Vector2:

	return $CameraAnchor.global_position

func get_wake_position() -> Vector2:
	## Where Hope wakes after being put to bed. Add a Marker2D called "WakePoint"
	## beside the bed. If there isn't one, she wakes at the entry point.
	var wp := get_node_or_null("WakePoint") as Node2D
	if wp:
		return wp.global_position
	return $EntryPoint.global_position
