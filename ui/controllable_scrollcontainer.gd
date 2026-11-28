extends ScrollContainer

var SCROLL_SPEED:float = 6.0
var scrollStrength:float = 0.0
var scrollbar:VScrollBar

func _ready() -> void:
	scrollbar = get_v_scroll_bar()
	visibility_changed.connect(_on_visibility_changed)
	_on_visibility_changed()

func _process(_delta):
	if scrollbar:
		scrollbar.value += ceil(scrollStrength*SCROLL_SPEED)

func _input(event:InputEvent):
	if event.is_action_pressed("ui_home"):
		scroll_vertical = 0
		accept_event()
		return
	if event.is_action_pressed("ui_end"):
		scrollbar.value = scrollbar.max_value
		accept_event()
		return

	var parent:Node = get_parent()
	if parent is Control:
		if event.is_action_pressed("ui_page_up", true):
			scrollByAmount(-parent.size.y)
			accept_event()
			return
		if event.is_action_pressed("ui_page_down", true):
			scrollStrength = 0
			scrollByAmount(parent.size.y)
			accept_event()
			return
	
	if event.is_action("ui_down") or event.is_action("ui_up"):
		scrollStrength = Input.get_action_strength("ui_down") - Input.get_action_strength("ui_up")
		accept_event()
		return

func scrollByAmount(amount:float) -> void:
	scroll_vertical += roundi(amount)

func _on_visibility_changed() -> void:
	var isVisible:bool = is_visible_in_tree()
	process_mode = Node.PROCESS_MODE_INHERIT if isVisible else Node.PROCESS_MODE_DISABLED
	set_process_input(isVisible)
	if not isVisible:
		scrollStrength = 0