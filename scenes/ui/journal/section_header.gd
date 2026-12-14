extends Control
## The "To-Do" / "Done" ribbon heading.

@onready var label: Label = $Label

func setup(text: String) -> void:
	label.text = text
