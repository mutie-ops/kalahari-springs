extends MarginContainer
## One line in the quest list: icon on the left, title and a one-sentence
## description on the right.
## kind: "active" (empty checkbox), "done" (checked box, faded text),
##       "prompt" (question mark)

const ICONS := {
	"active": preload("res://graphics/ui/journal-line-icon-checkbox-unchecked.png"),
	"done": preload("res://graphics/ui/journal-line-icon-checkbox-checked.png"),
	"prompt": preload("res://graphics/ui/journal-line-icon-question-mark.png"),
}
const DONE_TEXT_ALPHA := 0.55

@onready var icon: TextureRect = $HBox/Icon
@onready var text_column: VBoxContainer = $HBox/Text
@onready var title_label: Label = $HBox/Text/Title
@onready var desc_label: Label = $HBox/Text/Desc


func setup(kind: String, title: String, desc: String) -> void:
	icon.texture = ICONS.get(kind, ICONS["active"])
	title_label.text = title
	desc_label.text = desc
	text_column.modulate.a = DONE_TEXT_ALPHA if kind == "done" else 1.0
