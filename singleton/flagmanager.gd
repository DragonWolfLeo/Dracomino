extends Node

signal stateflag_changed(flag)
signal stateflag_set(flag)
signal stateflag_cleared(flag)
signal stateflags_reset()
signal stateflags_dirty()

class SpecialFlagHolderHandler:
	var flagHolder:FlagHolder:
		set(object):
			if object != flagHolder:
				if flagHolder != null and flagHolder.tree_exiting.is_connected(_clearFlagHolder):
					flagHolder.tree_exiting.disconnect(_clearFlagHolder)
				flagHolder = object
				if flagHolder != null:
					flagHolder.tree_exiting.connect(_clearFlagHolder)

	func setAsFlagHolder(object:FlagHolder):
		# Use this function for setting the handler
		flagHolder = object

	func _clearFlagHolder():
		flagHolder = null

	func setFlag(flag:String, value:Variant = null, temp:bool = false) -> void:
		if flagHolder != null:
			flagHolder.setFlag_command(flag, value, temp)

	func clearFlag(flag:String, temp:= false) -> void:
		if flagHolder != null:
			flagHolder.clearFlag(flag, temp)

	func count(countSetId:String, key:Variant = null, weight:Variant = null, add := false) -> void:
		if flagHolder != null:
			flagHolder.count_command(countSetId, key, weight, add)

var HANDLERS:Dictionary[StringName, SpecialFlagHolderHandler] = {
	MAIN = SpecialFlagHolderHandler.new(),
	WORLD = SpecialFlagHolderHandler.new(),
	SEED = SpecialFlagHolderHandler.new(),
	LEVEL = SpecialFlagHolderHandler.new(),
}

var flagHolders:Array = []
var stateFlags:Dictionary:
	get:
		if HANDLERS.MAIN.flagHolder:
			return HANDLERS.MAIN.flagHolder.stateFlags
		return {}
	set(value):
		if HANDLERS.MAIN.flagHolder:
			HANDLERS.MAIN.flagHolder.stateFlags = value
		else:
			printerr("Tried to set FlagManager.stateFlags while HANDLERS.MAIN.flagHolder is null!")

var queuedFlags:Array:
	get:
		if HANDLERS.MAIN.flagHolder:
			return HANDLERS.MAIN.flagHolder.queuedFlags
		return []
	set(value):
		if HANDLERS.MAIN.flagHolder:
			HANDLERS.MAIN.flagHolder.queuedFlags = value
		else:
			printerr("Tried to set FlagManager.queuedFlags while HANDLERS.MAIN.flagHolder is null!")

var IS_FLAG_SET_OPERATORS:Array[Dictionary] = [
	{
		split = "+",
		fn = func(a, b): return isFlagExpressionSet(a) and isFlagExpressionSet(b)
	},
	{
		split = "/",
		fn = func(a, b): return isFlagExpressionSet(a) or isFlagExpressionSet(b)
	},
	{
		startsWith = "!",
		fn = func(a:String): return not isFlagExpressionSet(a)
	},
]
var OPERATOR_SYMBOLS:Array[String] = ["=", "+", "/", "!"]

# === Virtuals ===
func _ready() -> void:
	SignalBus.registerSignalDistributor(stateflag_set, "stateflag_set")
	SignalBus.registerSignalDistributor(stateflag_changed, "stateflag_changed")
	SignalBus.registerSignalDistributor(stateflag_cleared, "stateflag_cleared")

# === Registration (Flag holders call on enter_tree) ===
func registerMonitoredFlagHolder(object: FlagHolder):
	if not flagHolders.has(object):
		object.stateflags_aboutToDirty.connect(_on_stateflags_aboutToDirty.bind(object))
		object.tree_exiting.connect(_unregisterMonitoredFlagHolder.bind(object), CONNECT_ONE_SHOT)
		# Send dirty signal if it comes with flags
		if object.monitoring and not(object.stateFlags.is_empty() and object.tempFlags.is_empty()):
			object.stateflags_aboutToDirty.emit(object.stateFlags.keys())
			flagHolders.append(object)
			object.stateflags_dirty.emit()
		else:
			flagHolders.append(object)

func _unregisterMonitoredFlagHolder(object: FlagHolder):
	object.stateflags_aboutToDirty.disconnect(_on_stateflags_aboutToDirty)
	flagHolders.erase(object)

# === State flag relay functions ===
func setFlag(flag:String, value:Variant = 1, temp:bool = false) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setFlag(flag, value, temp)
	
func setTempFlag(flag:String, value:Variant = 1) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setFlag(flag, value, true)
	
func queueFlag(flag:StringName) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.queuedFlags.append(flag)
	
func setQueuedFlags() -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setQueuedFlags()

func clearFlag(flag:StringName, temp:= false) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.clearFlag(flag, temp)
	
func clearTempFlag(flag:StringName) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.clearFlag(flag, true)

func isFlagSet(flag:StringName) -> bool:
	return _isFlagSet_basic(flag)

func isFlagExpressionSet(expression:String) -> bool:
	if expression.is_empty(): return false
	
	# Check if there's operators present and evaluate those instead
	for opconfig:Dictionary in IS_FLAG_SET_OPERATORS:
		if opconfig.has("split") and opconfig.split in expression:
			var arr = expression.split(opconfig.split, true, 1)
			if opconfig.has("fn"): return (opconfig.fn as Callable).callv(arr)
		elif opconfig.has("startsWith") and expression.begins_with(opconfig.startsWith):
			if opconfig.has("fn"): return (opconfig.fn as Callable).call(expression.trim_prefix(opconfig.startsWith))

	return _isFlagSet_basic(expression)

func _isFlagSet_basic(flag:StringName) -> bool:
	# Check if flag is set anywhere
	for fh in flagHolders:
		if not fh.monitoring:
			continue
		var result = fh.isFlagSet(flag)
		if result:
			return true

	return false
	
func getFlagValue(flag:StringName) -> Variant:
	var result = null
	var priority:float = 0.0
	for fh in flagHolders:
		if not fh.monitoring or (result != null and fh.priority <= priority):
			continue
		var value = fh.getFlagValue(flag)
		if value != null:
			result = value
			priority = fh.priority
	return result

func getIntFlagValue(flag:StringName) -> int:
	var result:Variant = getFlagValue(flag)
	if result is int or result is float:
		return int(result)
	return 0

func getTotalCountAmount(flag:StringName) -> int:
	var amount:int = 0
	for fh in flagHolders:
		if not fh.monitoring:
			continue
		amount += fh.getTotalCountAmount(flag)

	return amount
	
func count(countSetId:StringName, key:StringName = "", weight:int = 1, add := false) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.count(countSetId, key, weight, add)

# === Events ===
var _flagWasSet:Dictionary[StringName, bool]
var _flagPrevValue:Dictionary[StringName, Variant]
var _flagTotalCount:Dictionary[StringName, int]
func _on_stateflags_aboutToDirty(flags:Array, source:FlagHolder) -> void:
	# Store previous state of to-become-dirty flags
	for flag:StringName in flags:
		if not _flagWasSet.has(flag):
			_flagWasSet[flag] = _isFlagSet_basic(flag)
			_flagPrevValue[flag] = getFlagValue(flag)
			_flagTotalCount[flag] = getTotalCountAmount(flag)
	
	# Do this in a way that won't call this thousands of times in a frame
	if not stateflags_dirty.is_connected(_on_stateflags_dirty):
		stateflags_dirty.connect(_on_stateflags_dirty, CONNECT_ONE_SHOT)
	await source.stateflags_dirty
	stateflags_dirty.emit.call_deferred()

func _on_stateflags_dirty() -> void:
	# Emit registeredSignals for what actually happened
	for flag:StringName in _flagWasSet.keys():
		if _isFlagSet_basic(flag):
			if !_flagWasSet[flag]:
				stateflag_set.emit(flag)
		elif _flagWasSet[flag]:
			stateflag_cleared.emit(flag)
		
		var v1 = getFlagValue(flag)
		var v2 = _flagPrevValue[flag]
		if (
			typeof(v1) != typeof(v2)
			or (v1 != v2)
			or (_flagTotalCount[flag] != getTotalCountAmount(flag))
		):
			stateflag_changed.emit(flag)
	_flagWasSet.clear()
	_flagPrevValue.clear()
	_flagTotalCount.clear()