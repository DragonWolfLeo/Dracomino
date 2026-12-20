@tool extends TypingBar

func _ready():
	super()
	if not Engine.is_editor_hint():
		# Defer unfocus because this is in a subviewport
		if focus_exited.is_connected(_unfocus):
			focus_exited.disconnect(_unfocus)
			focus_exited.connect(_unfocus, CONNECT_DEFERRED)
