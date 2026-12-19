extends MarginContainer

var mode:Node
var ui:Node
var isLoaded:bool = false # TODO: Move this to mode

var targetSaveFileNum:int = 0
var targetSaveSlotName:String = "File 0"
var globalZoom:int = 1:
	set(value):
		if value < 1:
			globalZoom = 1
		else:
			globalZoom = value

@onready var gameViewport:SubViewport = %GameViewport
@onready var subviewportContainer:SubViewportContainer = $SubViewportContainer

var NATIVE_VIEWPORT_SIZE:Vector2i = Vector2i(540, 540)

var _virtualKeyboardHeight:int = 0

signal game_loaded()
signal game_data_loaded(data:Dictionary)

func changeMode(packedScene:PackedScene):
	if packedScene == null:
		printerr("Game.changeMode: packedScene is null!")
		return
	if mode: 
		mode.queue_free()
		mode = null
		isLoaded = false
	mode = packedScene.instantiate()
	# Don't use subviewport on mobile web because it's bugged
	if Config.isMobile and Config.isWeb:
		add_child(mode)
	else:
		gameViewport.add_child(mode)

func _ready():
	_setUpSingletonSignals.call_deferred()
	loadMainScene.call_deferred()
	updateMobileMargin.call_deferred()

	# Don't use subviewport on mobile web because it's bugged
	if Config.isMobile and Config.isWeb:
		subviewportContainer.hide()
		get_viewport().gui_focus_changed.connect(_on_gui_focused_changed)

func _process(_delta: float) -> void:
	if Config.isMobile and not Config.isEditor:
		var current:int = DisplayServer.virtual_keyboard_get_height()
		if _virtualKeyboardHeight != current:
			_virtualKeyboardHeight = current
			updateMobileMargin()

func updateMobileMargin() -> void:
	var zoom:int = max(1, globalZoom if Config.windowScaling else 1)
	if Config.isMobile and not Config.isEditor:
		# Set margins to display safe area
		var rect:Rect2i = DisplayServer.get_display_safe_area()
		var screenSize:Vector2i = DisplayServer.window_get_size()
		add_theme_constant_override("margin_top", floori(rect.position.y / zoom))
		add_theme_constant_override("margin_left", floori(rect.position.x / zoom))
		add_theme_constant_override("margin_right", floori((screenSize.x - rect.end.x) / zoom))
		add_theme_constant_override("margin_bottom", floori((screenSize.y - rect.end.y) / zoom))

func _setUpSingletonSignals() -> void: # Set up signals to singleton objects
	# Set up trap link signal
	SignalBus.getSignal("stateflag_set", "trap_link").connect(Archipelago.set_traplink.bind(true))
	SignalBus.getSignal("stateflag_cleared", "trap_link").connect(Archipelago.set_traplink.bind(false))

	# Make the EnergyLink tag appear when energy link is enabled
	SignalBus.getSignal("stateflag_set", "energy_link").connect(Archipelago.set_tag.bind("EnergyLink", true))
	SignalBus.getSignal("stateflag_cleared", "energy_link").connect(Archipelago.set_tag.bind("EnergyLink", false))

	# Debug touch flag
	SignalBus.getSignal("stateflag_set", "emulate_touch").connect(Input.set.bind("emulate_touch_from_mouse", true))
	SignalBus.getSignal("stateflag_cleared", "emulate_touch").connect(Input.set.bind("emulate_touch_from_mouse", false))

	# Updating dialogue lowers trap duration
	DialogueManager.dialogue_updated.connect(SignalBus.getSignal("effect_duration_down").emit.unbind(2))

	# Sync nonlocal item send setting with GodotAP
	SignalBus.getSignal("setting_changed", "showNonlocalItemSends").connect(
		func(): Archipelago.AP_HIDE_NONLOCAL_ITEMSENDS = not Config.getSetting("showNonlocalItemSends", false)
	)

	if Config.windowScaling:
		# Update window size
		var window:Window = get_window()
		SignalBus.getSignal("setting_changed", "auto_scaleUI").connect(_on_window_size_changed.bind(window))
		window.size_changed.connect(_on_window_size_changed.bind(window))
		_on_window_size_changed(window)
	else:
		# Update viewport size
		SignalBus.getSignal("setting_changed", "auto_scaleUI").connect(_on_gameViewport_size_changed)
		gameViewport.size_changed.connect(_on_gameViewport_size_changed)

	# Archipelago
	Archipelago.creds_updated.connect((Archipelago.config as DracominoConfigManager).update_credentials)
	

func _on_gameViewport_size_changed() -> void:
	# Update game subviewport size. Seems more stable, but won't be good for mobile web since we don't have the subviewport enabled there
	assert(not Config.windowScaling)
	if Config.windowScaling: return
	if Config.getSetting("auto_scaleUI", true):
		# Zoom in viewport based on screen size
		var targetXScale:int = floori(gameViewport.size.x/NATIVE_VIEWPORT_SIZE.x)
		var targetYScale:int = ceili(gameViewport.size.y/NATIVE_VIEWPORT_SIZE.y)
		globalZoom = max(1, min(targetXScale, targetYScale))
		gameViewport.size_2d_override = gameViewport.size / globalZoom
	else:
		globalZoom = 1
		gameViewport.size_2d_override = gameViewport.size

func _on_window_size_changed(window:Window) -> void:
	# Update window size. This is better for mobile in general, but the Android app can't handle it for some reason, so it's just for mobile web
	assert(Config.windowScaling)
	if not Config.windowScaling: return
	if Config.getSetting("auto_scaleUI", true):
		if Config.isMobile and Config.isWeb:
			globalZoom = 2
		else:
			# Zoom in viewport based on screen size
			var targetXScale:int = floori(window.size.x/NATIVE_VIEWPORT_SIZE.x)
			var targetYScale:int = ceili(window.size.y/NATIVE_VIEWPORT_SIZE.y)
			globalZoom = max(1, min(targetXScale, targetYScale))
	else:
		globalZoom = 1
	window.content_scale_factor = globalZoom
	updateMobileMargin.call_deferred()

func loadMainScene():
	get_tree().change_scene_to_file("res://singleton/main.tscn") # Overwrite the previous version's scene
	changeMode(load("res://mode/titlescreen.tscn"))

func reset():
	pass
	
func saveGame(data:={}, path:String = Config.SAVEFILEPATH):
	data.merge(Config.exportVersion())
	data.merge({
	})
	
	var error = UserData.saveDataToFile(data, path)
	if !error: print("Saved game")
	
func loadGameData(data:Dictionary):
	if data.has("error"):
		printerr("Error loading file")
		return

	newGame()
	isLoaded = true
	game_loaded.emit()
	game_data_loaded.emit(data)
	
func newGame():
	var packedScene = load("res://mode/gamesplit.tscn")
	if packedScene == null: return
	reset()
	changeMode(packedScene)
	isLoaded = true
	game_loaded.emit()

func waitIfNotLoaded() -> void:
	if !isLoaded:
		await game_loaded

func loadTitle() -> void: ## Return to title screen # TODO: This doesn't work correctly!
	Archipelago.force_disconnect()
	var packedScene = load("res://mode/titlescreen.tscn")
	changeMode(packedScene)

# Workaround for line edits not being usable in mobile web
var _lastFocused:Control
func _on_gui_focused_changed(node:Control):
	if Config.isMobile and Config.isWeb:
		if _lastFocused == node:
			return
		if node is LineEdit:
			var text:Variant = JavaScriptBridge.eval("prompt(\"Submit text\", \"%s\");"%node.text, true)
			if text is String:
				node.text = text
			node.release_focus()
		_lastFocused = node