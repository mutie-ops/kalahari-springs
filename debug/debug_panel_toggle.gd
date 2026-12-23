extends CanvasLayer
class_name DebugPanel
## Toggle the debug panel with the ~ key.
## While open, other game scripts should check DebugPanel.is_open and ignore input.

static var is_open: bool = false   # static = readable from anywhere as DebugPanel.is_open

var _player_was_frozen: bool = false


func _ready() -> void:
	visible = false
	is_open = false
	if not OS.is_debug_build():
		queue_free()   # release builds: panel doesn't exist


func _exit_tree() -> void:
	# The level scene gets reloaded on load/continue; never leave the lock stuck on.
	is_open = false


# _input (not _unhandled_input) so ~ works even while a text field has focus.
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode == KEY_QUOTELEFT:
		if not visible and Dialogic.current_timeline != null:
			return
		_set_open(not visible)
		get_viewport().set_input_as_handled()   # keeps "~" from being typed into a field


func _set_open(open: bool) -> void:
	visible = open
	is_open = open

	# level.gd already uses player.frozen for forced bedtime, so reuse it here.
	var player = get_parent().get_node_or_null("Objects/Player")
	if open:
		if player:
			_player_was_frozen = player.frozen
			player.frozen = true
	else:
		get_viewport().gui_release_focus()   # last-edited field stops eating keys
		if player:
			player.frozen = _player_was_frozen
