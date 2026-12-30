extends Control

@onready var versionLabel:Label = %VersionLabel
@onready var SUBMENU:Dictionary[StringName, Control] = {
	MAIN = %MainScreen,
	FILE_SELECT = %FileSelectScreen,
	NEW_GAME = %NewGameScreen,
}

var CHANGELOG_WINDOW_SCENE:PackedScene = load("res://ui/changelog_window.tscn")
var LICENSES_WINDOW_SCENE:PackedScene = load("res://ui/licenses_window.tscn")
var UPDATE_NEWS_WINDOW_SCENE:PackedScene = load("res://ui/updatenews_window.tscn")
var MOBILE_WEB_NOTICE_WINDOW_SCENE:PackedScene = load("res://ui/mobilewebnotice_window.tscn")
static var AUTO_UPDATE_NEWS_POPUP_TIME:float = 1.5

# === Virtuals ===
func _ready() -> void:
	var savesExist:bool = UserData.doSavesExist()
	
	for v:Control in SUBMENU.values():
		v.hidden.connect(_on_submenu_hidden.bind(v), CONNECT_DEFERRED)
	showSubmenu()
	
	updateVersionInfo()
	var btn_exit:Button = %Button_Exit
	if btn_exit is Button:
		btn_exit.visible = !Config.isWeb
		var tree:SceneTree = get_tree()
		if tree:
			btn_exit.pressed.connect(tree.quit)

	# Continue button
	var btn_Continue:Button = %Button_Continue
	if btn_Continue is Button:
		btn_Continue.disabled = !savesExist
		btn_Continue.pressed.connect(showSubmenu.bind(SUBMENU.FILE_SELECT))

	# Continue button
	var btn_New:Button = %Button_New
	if btn_New is Button:
		btn_New.pressed.connect(showSubmenu.bind(SUBMENU.NEW_GAME))

	var tween:Tween = create_tween()
	tween.tween_callback(checkIsNewVersion).set_delay(AUTO_UPDATE_NEWS_POPUP_TIME)

	if Config.isWeb and Config.isMobile and UserData.saveIndex.is_empty():
		var tween2:Tween = create_tween()
		tween2.tween_callback(makeWebNoticePopup).set_delay(AUTO_UPDATE_NEWS_POPUP_TIME)

	if Config.isWeb and JavaScriptBridge.pwa_needs_update():
		makePWAUpdatePopup()

func _gui_input(event: InputEvent) -> void:
	if (
		event.is_action_pressed("ui_accept") 
		or event.is_action_pressed("ui_left")
		or event.is_action_pressed("ui_right")
		or event.is_action_pressed("ui_up")
		or event.is_action_pressed("ui_down")
	):
		var nextValidFocus:Control = find_next_valid_focus()
		if nextValidFocus:
			nextValidFocus.grab_focus()
			accept_event()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug"):
		showLogViewer()

# === Functions ===
func updateVersionInfo() -> void: ## Fill in version info on bottom of title screen
	var versionInfo:String = Config.getVersionNum(true)
	if versionLabel is Label:
		versionLabel.text = versionLabel.text.format({
			versionNum=versionInfo,
			patchInfo = "",
		})

func showSubmenu(menu:Control = SUBMENU.MAIN) -> void: ## Show menu while hiding other menus
	# Hide all menus
	for v:Control in SUBMENU.values():
		v.visible = menu == v

	grab_focus()

func checkIsNewVersion() -> void:
	if Config.isNewVersion:
		_on_ButtonUpdateNews_pressed()
		Config.isNewVersion = false

func makeWebNoticePopup() -> void:
	var _window:Window = MOBILE_WEB_NOTICE_WINDOW_SCENE.instantiate() as Window
	_window.popup_exclusive_centered(self)

func makePWAUpdatePopup() -> void:
	var _popup:ConfirmationDialog = ConfirmationDialog.new()
	_popup.dialog_text = "An update is available. Update now?"
	_popup.confirmed.connect(JavaScriptBridge.pwa_update)
	_popup.popup_exclusive_centered(self)
	_popup.close_requested.connect(_popup.queue_free)
	_popup.visibility_changed.connect(_popup.queue_free)

func showLogViewer() -> void:
	var logviewer:AcceptDialog = (load("res://ui/logviewer.tscn") as PackedScene).instantiate()
	add_child(logviewer)
	logviewer.popup_centered()
	logviewer.visibility_changed.connect(logviewer.queue_free)
	
# === Events ===
func _on_ButtonChangeLog_pressed() -> void:
	var _window:Window = CHANGELOG_WINDOW_SCENE.instantiate() as Window
	_window.popup_exclusive_centered(self)

func _on_ButtonLicenses_pressed() -> void:
	var _window:Window = LICENSES_WINDOW_SCENE.instantiate() as Window
	_window.popup_exclusive_centered(self)

func _on_ButtonUpdateNews_pressed() -> void:
	var _window:Window = UPDATE_NEWS_WINDOW_SCENE.instantiate() as Window
	_window.popup_exclusive_centered(self)

func _on_submenu_hidden(menu:Control) -> void:
	for v:Control in SUBMENU.values():
		if v.visible:
			return
	# Return to main menu if no menu is visible
	showSubmenu()

func _on_ButtonLogs_pressed() -> void:
	showLogViewer()
