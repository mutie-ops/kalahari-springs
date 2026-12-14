extends TextureButton
## The journal icon in the HUD. It only asks the journal to toggle.

func _ready() -> void:
	pressed.connect(func() -> void: get_tree().call_group("journal", "toggle"))
	
