class_name WaterDropMeter
extends Node2D
## The one water meter used by Hope and every NPC.
##
## It is a water droplet that appears beside a character while she is stooping to fill
## or empty a container. Filling: the droplet fills from the bottom to the top.
## Emptying: the same animation runs in reverse (top to bottom).
##
## Two sizes: BUCKET (small, quick) and ROLLER (large, slower).
## The droplet is drawn in code, so there is no art to import. To use your own art
## later, replace _draw().
##
## You never place this node yourself. npc_base.gd and player.gd each create one in
## _ready() and call  await meter.run(size, filling)  when the stoop begins.
##
## ALL the numbers you might want to tune are the constants just below.

signal finished

enum Size { BUCKET, ROLLER }

## Seconds the animation lasts.
const FILL_SECONDS := {Size.BUCKET: 5.0, Size.ROLLER: 8.0}
const EMPTY_SECONDS := {Size.BUCKET: 2.0, Size.ROLLER: 4.0}

## Droplet width and height in pixels.
const DROP_SIZE := {Size.BUCKET: Vector2(8, 12), Size.ROLLER: Vector2(12, 18)}

## Where the droplet sits, measured from the stooping character's origin.
## +x is to the right. Tune this if it overlaps or floats too far from the character.
const OFFSET := Vector2(18, -6)

const COLOR_WATER := Color(0.25, 0.6, 0.95, 1.0)
const COLOR_BACK := Color(0.05, 0.1, 0.2, 0.55)
const COLOR_EDGE := Color(1, 1, 1, 0.9)

## 0.0 = empty droplet, 1.0 = full droplet.
var level: float = 0.0:
	set(value):
		level = clampf(value, 0.0, 1.0)
		queue_redraw()

var _size: int = Size.BUCKET
var _tween: Tween = null
var _running: bool = false


func _ready() -> void:
	visible = false
	z_index = 100          # always drawn on top of characters and buildings
	position = OFFSET


# ── using the meter ────────────────────────────────────────────────
func duration_for(size: int, filling: bool) -> float:
	var table: Dictionary = FILL_SECONDS if filling else EMPTY_SECONDS
	return float(table[size])


func run(size: int, filling: bool, duration: float = -1.0) -> void:
	## Shows the droplet and animates it. Finishes (and hides) when the animation ends.
	## Use it as:   await meter.run(WaterDropMeter.Size.BUCKET, true)
	if _running:
		cancel()
	_running = true
	_size = size
	var seconds := duration if duration > 0.0 else duration_for(size, filling)
	level = 0.0 if filling else 1.0
	visible = true
	_tween = create_tween()
	_tween.tween_property(self, "level", 1.0 if filling else 0.0, seconds)
	_tween.finished.connect(_complete, CONNECT_ONE_SHOT)
	await finished


func cancel() -> void:
	## Stops early (e.g. a new day starts). Anyone awaiting run() carries on.
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_complete()


func _complete() -> void:
	if not _running:
		return
	_running = false
	visible = false
	finished.emit()


# ── drawing ────────────────────────────────────────────────────────
func _droplet_outline(size_px: Vector2) -> PackedVector2Array:
	## A teardrop: a point at the top, a round belly at the bottom.
	var radius := size_px.x * 0.5
	var half_h := size_px.y * 0.5
	var center := Vector2(0.0, half_h - radius)
	var tip := Vector2(0.0, -half_h)
	var dist := center.distance_to(tip)
	var phi := acos(clampf(radius / dist, 0.0, 1.0))      # where the straight sides meet the belly
	var points := PackedVector2Array([tip])
	var steps := 16
	for i in range(steps + 1):
		var a := phi + (TAU - 2.0 * phi) * float(i) / float(steps)
		points.append(center + Vector2(sin(a), -cos(a)) * radius)
	return points


func _draw() -> void:
	var size_px: Vector2 = DROP_SIZE[_size]
	var outline := _droplet_outline(size_px)
	draw_colored_polygon(outline, COLOR_BACK)
	if level > 0.0:
		var bottom := size_px.y * 0.5
		var water_top := bottom - size_px.y * level
		var box := PackedVector2Array([
			Vector2(-size_px.x, water_top), Vector2(size_px.x, water_top),
			Vector2(size_px.x, bottom + 1.0), Vector2(-size_px.x, bottom + 1.0)])
		for piece in Geometry2D.intersect_polygons(outline, box):
			if piece.size() >= 3:
				draw_colored_polygon(piece, COLOR_WATER)
	var closed := outline.duplicate()
	closed.append(outline[0])
	draw_polyline(closed, COLOR_EDGE, 1.0)
