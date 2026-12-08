@tool
extends "res://godot_ap/ui/console/rich_text_console.gd"

var SCROLL_SPEED:float = 6.0
var scrollStrength:float = 0.0
var scrollbar:VScrollBar

func _ready() -> void:
	if Engine.is_editor_hint(): return
	super()
	if scroll_cont:
		scrollbar = scroll_cont.get_v_scroll_bar()
	visibility_changed.connect(_on_visibility_changed)

func _process(_delta):
	if Engine.is_editor_hint(): return
	if scrollbar:
		scrollbar.value += ceil(scrollStrength*SCROLL_SPEED)

func _gui_input(event):
	if Engine.is_editor_hint(): return
	if event.is_action_pressed("ui_home"):
		scroll_top()
		accept_event()
		return
	if event.is_action_pressed("ui_end"):
		scroll_bottom()
		accept_event()
		return
	if event.is_action_pressed("ui_page_up", true):
		scroll_by_abs(-size.y)
		accept_event()
		return
	if event.is_action_pressed("ui_page_down", true):
		scrollStrength = 0
		scroll_by_abs(size.y)
		accept_event()
		return
	if event.is_action_pressed("ui_text_caret_up", true):
		scrollStrength = 0
		scroll_by_abs(-get_line_height())
		accept_event()
		return
	if event.is_action_pressed("ui_text_caret_down", true):
		scroll_by_abs(get_line_height())
		accept_event()
		return
	if (
		(event.is_action("scrollUp") or event.is_action("scrollDown"))
		and not (Input.is_action_pressed("ui_text_caret_up") or Input.is_action_pressed("ui_text_caret_down"))
	):
		scrollStrength = Input.get_action_strength("scrollDown") - Input.get_action_strength("scrollUp")
		accept_event()
		return

func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		scroll_bottom()

