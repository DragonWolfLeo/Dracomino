extends Node

signal stateflag_changed(flag)
signal stateflag_set(flag)
signal stateflag_cleared(flag)
signal stateflags_reset()
signal stateflags_dirty()

class SpecialFlagHolderHandler:
	## The FlagHolder assigned to this handler
	var flagHolder:FlagHolder:
		set(object):
			if object != flagHolder:
				if flagHolder != null and flagHolder.tree_exiting.is_connected(_clearFlagHolder):
					flagHolder.tree_exiting.disconnect(_clearFlagHolder)
				flagHolder = object
				if flagHolder != null:
					flagHolder.tree_exiting.connect(_clearFlagHolder)

	## Assign a FlagHolder to the handler
	func setAsFlagHolder(object:FlagHolder):
		# Use this function for setting the handler
		flagHolder = object

	func _clearFlagHolder():
		flagHolder = null

	## Set a flag on the handler's FlagHolder if one is assigned, otherwise nothing happens.
	func setFlag(flag:String, value:Variant = null) -> void:
		if flagHolder != null:
			flagHolder.setFlag_command(flag, value)

	## Clear a flag from the handler's FlagHolder if one is assigned, otherwise nothing happens.
	func clearFlag(flag:String) -> void:
		if flagHolder != null:
			flagHolder.clearFlag(flag)

	## Count a flag on the handler's FlagHolder if one is assigned, otherwise nothing happens.
	func count(countSetId:String, key:Variant = null, weight:Variant = null, add := false) -> void:
		if flagHolder != null:
			flagHolder.count_command(countSetId, key, weight, add)

	## Set count threshold on the handler's FlagHolder if one is assigned, otherwise nothing happens.
	func setCountThreshold(countSetId:String, weight:Variant = null) -> void:
		if flagHolder != null:
			flagHolder.setCountThreshold_command(countSetId, weight)

var HANDLERS:Dictionary[StringName, SpecialFlagHolderHandler] = {
	MAIN = SpecialFlagHolderHandler.new(),
	WORLD = SpecialFlagHolderHandler.new(),
	SEED = SpecialFlagHolderHandler.new(),
	LEVEL = SpecialFlagHolderHandler.new(),
}

var flagHolders:Array[FlagHolder] = []
var stateFlags:Dictionary[StringName, FlagHolder.StateFlag]:
	get:
		if HANDLERS.MAIN.flagHolder:
			return HANDLERS.MAIN.flagHolder.stateFlags
		return {} as Dictionary[StringName, FlagHolder.StateFlag]
	set(value):
		if HANDLERS.MAIN.flagHolder:
			HANDLERS.MAIN.flagHolder.stateFlags = value
		else:
			printerr("Tried to set FlagManager.stateFlags while HANDLERS.MAIN.flagHolder is null!")

var queuedFlags:Array[StringName]:
	get:
		if HANDLERS.MAIN.flagHolder:
			return HANDLERS.MAIN.flagHolder.queuedFlags
		return [] as Array[StringName]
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
## Register a FlagHolder to the FlagManager.
## This is automatically called by FlagHolders on entering tree. There's no need to use this function elsewhere.
func registerMonitoredFlagHolder(object: FlagHolder) -> void:
	if not flagHolders.has(object):
		object.stateflags_aboutToDirty.connect(_on_stateflags_aboutToDirty.bind(object))
		object.stateflag_aboutToDirty.connect(_on_stateflag_aboutToDirty.bind(object))
		object.tree_exiting.connect(_unregisterMonitoredFlagHolder.bind(object), CONNECT_ONE_SHOT)
		# Send dirty signal if it comes with flags
		if object.monitoring and not(object.stateFlags.is_empty() and object.internalFlags.is_empty()):
			object.stateflags_aboutToDirty.emit(object.stateFlags.keys() as Array[StringName])
			flagHolders.append(object)
			object.stateflags_dirty.emit()
		else:
			flagHolders.append(object)

func _unregisterMonitoredFlagHolder(object: FlagHolder) -> void:
	object.stateflags_aboutToDirty.disconnect(_on_stateflags_aboutToDirty)
	object.stateflag_aboutToDirty.disconnect(_on_stateflag_aboutToDirty)
	flagHolders.erase(object)

# === State flag relay functions ===
## Set a flag on the main FlagHolder
func setFlag(flag:String, value:Variant = 1) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setFlag(flag, value)

## Set a bool flag on the main FlagHolder
func setBoolFlag(flag:String, value:bool = true) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setBoolFlag(flag, value)

## Set an int flag on the main FlagHolder
func setIntFlag(flag:String, value:int = 1) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setIntFlag(flag, value)

## Set a string flag on the main FlagHolder
func setStringFlag(flag:String, value:String = "") -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setStringFlag(flag, value)

## Set an internal flag on the main FlagHolder
func setInternalFlag(flag:String) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setInternalFlag(flag)

## Queue a flag on the main FlagHolder
func queueFlag(flag:StringName) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.queuedFlags.append(flag)

## Apply queued flags on the main FlagHolder
func setQueuedFlags() -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setQueuedFlags()

## Clear a flag from the main FlagHolder
func clearFlag(flag:StringName) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.clearFlag(flag)

## Clear an internal flag from the main FlagHolder
func clearInternalFlag(flag:StringName) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.clearInternalFlag(flag)

## Check if any monitored FlagHolder has a flag set
func isFlagSet(flag:StringName) -> bool:
	return _isFlagSet_basic(flag)

## Evaluate a flag expression. See FlagManager.IS_FLAG_SET_OPERATORS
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

## Get the value of highest priority FlagHolder with a value set
func getFlagValue(flag:StringName) -> Variant:
	var result:Variant = null
	var priority:float = 0.0
	for fh in flagHolders:
		if not fh.monitoring or (result != null and fh.priority <= priority):
			continue
		var value:Variant = fh.getFlagValue(flag)
		if value:
			result = value
			priority = fh.priority
	return result

## Get the int value of the highest priority FlagHolder with a value set
func getIntFlagValue(flag:StringName) -> int:
	var result:int = 0
	var priority:float = 0.0
	for fh in flagHolders:
		if not fh.monitoring or (result and fh.priority <= priority):
			continue
		var value:int = fh.getIntFlagValue(flag)
		if value:
			result = value
			priority = fh.priority
	return result

## Get the string value of the highest priority FlagHolder with a value set
func getStringFlagValue(flag:StringName) -> String:
	var result:String = ""
	var priority:float = 0.0
	for fh in flagHolders:
		if not fh.monitoring or (not result.is_empty() and fh.priority <= priority):
			continue
		var value:String = fh.getStringFlagValue(flag)
		if not value.is_empty():
			result = value
			priority = fh.priority
	return result

## Get the total count value of all monitored FlagHolders
func getTotalCountAmount(flag:StringName) -> int:
	var amount:int = 0
	for fh in flagHolders:
		if not fh.monitoring:
			continue
		amount += fh.getTotalCountAmount(flag)

	return amount

## Count a flag on the main FlagHolder
func count(countSetId:StringName, key:StringName = "", weight:int = 1, add := false) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.count(countSetId, key, weight, add)

## Set count threshold on the main FlagHolder
func setCountThreshold(countSetId:StringName, weight:int = 1) -> void:
	if HANDLERS.MAIN.flagHolder != null:
		HANDLERS.MAIN.flagHolder.setCountThreshold(countSetId, weight)

# === Events ===
var _flagWasSet:Dictionary[StringName, bool]
var _flagPrevValue:Dictionary[StringName, Variant]
var _flagTotalCount:Dictionary[StringName, int]
func _on_stateflag_aboutToDirty(flag:StringName, source:FlagHolder) -> void:
	# Store previous state of to-become-dirty flag
	if _flagWasSet.has(flag):
		return

	_cacheDirtyStateFlag(flag)
	_waitFor_stateflags_dirty(source)

func _on_stateflags_aboutToDirty(flags:Array[StringName], source:FlagHolder) -> void:
	# Store previous state of to-become-dirty flags
	for flag:StringName in flags:
		if not _flagWasSet.has(flag):
			_cacheDirtyStateFlag(flag)
	_waitFor_stateflags_dirty(source)

func _cacheDirtyStateFlag(flag:StringName) -> void:
	_flagWasSet[flag] = _isFlagSet_basic(flag)
	_flagPrevValue[flag] = getFlagValue(flag)
	_flagTotalCount[flag] = getTotalCountAmount(flag)

func _waitFor_stateflags_dirty(source:FlagHolder) -> void:	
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
		
		var v1:Variant = getFlagValue(flag)
		var v2:Variant = _flagPrevValue[flag]
		if (
			typeof(v1) != typeof(v2)
			or (v1 != v2)
			or (_flagTotalCount[flag] != getTotalCountAmount(flag))
		):
			stateflag_changed.emit(flag)
	_flagWasSet.clear()
	_flagPrevValue.clear()
	_flagTotalCount.clear()