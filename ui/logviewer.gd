extends AcceptDialog

const LOG_DIRECTORY:String = "user://logs/"
func _ready() -> void:
	hide()
	focus_exited.connect(queue_free)
	loadLogs()

func loadLogs() -> void:
	if not DirAccess.dir_exists_absolute(LOG_DIRECTORY):
		showText("Log directory doesn't exist.")
		return
	showText("The following is all Godot logs stored in this game's user directory:\n")
	var filenames:PackedStringArray = DirAccess.get_files_at(LOG_DIRECTORY)
	for filename:String in filenames:
		if filename.get_extension().to_lower() == "log":
			loadLog(LOG_DIRECTORY + filename)

func loadLog(path:String) -> void:
	showText("=====\n" + path.get_file() + "\n=====\n")
	if !FileAccess.file_exists(path):
		showText("Could not load this log")
		return
	
	var file := FileAccess.open(path, FileAccess.READ)
	showText(file.get_as_text())

func showText(text:String) -> void:
	$TextEdit.text += text
