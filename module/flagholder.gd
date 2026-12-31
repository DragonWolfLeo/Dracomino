extends Node
class_name FlagHolder

signal stateflag_changed(flag:StringName)
signal stateflag_set(flag:StringName)
signal stateflag_cleared(flag:StringName)
signal stateflags_aboutToDirty(flags:Array[StringName])
signal stateflag_aboutToDirty(flag:StringName)
signal stateflags_dirty()
signal stateflags_reset()

# === Static Variables ===
static var PRIORITY:Dictionary[StringName, float] = {
	OBJECT = 6,
	DIALOGUE = 5,
	LEVEL = 4,
	WORLD = 3,
	SEED = 2,
	MAIN = 1,
}

# === Variables ===
@export var priority:float = 0
@export var defaultThreshold:int = 1
var stateFlags:Dictionary[StringName, StateFlag]		
var internalFlags:Dictionary[StringName, StateFlag]
var queuedFlags:Array[StringName]
var monitoring:bool = true:
	set(value):
		if stateFlags.is_empty() and internalFlags.is_empty():
			# No need to be dirty if this is just empty
			monitoring = value
		elif value != monitoring:
			stateflags_aboutToDirty.emit(stateFlags.keys() as Array[StringName])
			monitoring = value
			stateflags_dirty.emit()

var IS_FLAG_SET_OPERATORS:Array[Dictionary] = [
	{
		split = "=",
		fn = func(a, b): return isFlagEqual(a, b)
	},
]

# === Classes ===
class StateFlag:
	func _init() -> void:
		assert(false, "This is an abstract class. Don't initialize this directly!")
		
	func isSet() -> bool:
		return _getBoolValue()
	func getValue() -> Variant:
		return _getValue()
	func _getValue() -> Variant:
		return false
	func _getBoolValue() -> bool:
		return false
	func getIntValue() -> int:
		return _getIntValue()
	func _getIntValue() -> int:
		return 0
	func getStringValue() -> String:
		return _getStringValue()
	func _getStringValue() -> String:
		return ""
	func toJSON() -> Variant:
		return _toJSON()
	func _toJSON() -> Variant:
		return null


class IntStateFlag extends StateFlag:
	var value:int: set = _set_value
	func _init(initial_value:int = 1) -> void:
		value = initial_value
	func _to_string() -> String:
		return _getStringValue()
	func _getValue() -> Variant:
		return _getIntValue()
	func _getBoolValue() -> bool:
		return bool(value)
	func _getIntValue() -> int:
		return value
	func _getStringValue() -> String:
		return str(value)
	func _toJSON() -> Variant:
		return value
	func _set_value(_value:int) -> void:
		value = _value


class StringStateFlag extends StateFlag:
	var value:String
	func _init(initial_value:String = "") -> void:
		value = initial_value
	func _to_string() -> String:
		return _getStringValue()
	func _getValue() -> Variant:
		return _getStringValue()
	func _getBoolValue() -> bool:
		return not value.is_empty()
	func _getStringValue() -> String:
		return value
	func _toJSON() -> Variant:
		return value

class CountStateFlag extends IntStateFlag:
	var collection:Dictionary[StringName, int]
	var threshold:int = 1
	func _init(initial_threshold:int = 1) -> void:
		threshold = initial_threshold
	func _to_string() -> String:
		return str(collection)
	func _getValue() -> Variant:
		return value
	func _getBoolValue() -> bool:
		return value >= threshold
	func _getIntValue() -> int:
		return value
	func _toJSON() -> Variant:
		return collection
	func addToEntry(key:StringName, amount:int) -> void:
		if collection.has(key):
			collection[key] += amount
			value += amount
		else:
			setEntry(key, amount)
	func setEntry(key:StringName, amount:int) -> void:
		if collection.has(key):
			value -= collection[key]
		collection[key] = amount
		value += amount
	func isKeySet(key:StringName) -> bool:
		if collection.has(key):
			return collection[key] > 0
		return false

# === Virtuals ===
func _init(_priority:float = 0.0) -> void:
	name = "FlagHolder"
	priority = _priority

func _enter_tree() -> void:
	FlagManager.registerMonitoredFlagHolder(self)

func _exit_tree() -> void:
	monitoring = false

# === Functions ===
func resetStateFlags() -> void:
	stateFlags.clear()
	internalFlags.clear()
	queuedFlags.clear()
	stateflags_reset.emit()

## Load a saved state flag json
func import(json:Dictionary) -> void:
	var dirtykeys:Array[StringName]
	dirtykeys.append_array(stateFlags.keys())
	dirtykeys.append_array(json.keys())
	stateflags_aboutToDirty.emit(dirtykeys)
	stateFlags.clear()
	for key:Variant in json.keys():
		var stringkey:StringName = str(key)
		match typeof(json[key]):
			TYPE_STRING, TYPE_STRING_NAME:
				stateFlags[stringkey] = StringStateFlag.new(str(json[key]))
			TYPE_INT, TYPE_FLOAT, TYPE_BOOL:
				stateFlags[stringkey] = IntStateFlag.new(int(json[key]))
			TYPE_DICTIONARY:
				var countSet:CountStateFlag = CountStateFlag.new(defaultThreshold)
				stateFlags[stringkey] = countSet
				var countJson:Dictionary = json[key]
				for countKey:Variant in countJson.keys():
					var stringcountkey:StringName = str(countKey)
					if countJson[countKey]:
						countSet.setEntry(stringcountkey, int(countJson[countKey]))
						_set_counted_flag(stringkey, stringcountkey)
	stateflags_dirty.emit()

## Save state flags
func export() -> Dictionary:
	var ret:Dictionary = {}
	for key:StringName in stateFlags.keys():
		ret[key] = stateFlags[key].toJSON()
	return ret

## Version of `setFlag` that is used by command manager
func setFlag_command(flag:String, value:Variant = null) -> void:
	# Accept single string with space
	if value == null:
		if " " in flag:
			var arr = flag.split(" ", false, 1)
			arr.resize(2)
			value = arr[1]
			flag = arr[0]
		else:
			# Default to 1
			value = 1

	setFlag(flag, value)

## Assign a value to a flag
func setFlag(flag:StringName, value:Variant = 1) -> void:
	match typeof(value):
		TYPE_STRING, TYPE_STRING_NAME:
			setStringFlag(flag, value as String)
		TYPE_INT, TYPE_FLOAT, TYPE_BOOL:
			setIntFlag(flag, int(value))
		_:
			print("FlagHolder.setFlag warning: Attempted to set flag to unsupported value {value}. This will clear the flag instead!".format({value=value}))
			clearFlag(flag)

## Assign a bool value to a flag (converts to an int)
func setBoolFlag(flag:StringName, value:bool = true) -> void:
	setIntFlag(flag, int(value))

## Assign an int value to a flag
func setIntFlag(flag:StringName, value:int = 1) -> void:
	if not value:
		clearFlag(flag)
		return
	if not stateFlags.get(flag) is IntStateFlag:
		stateflag_aboutToDirty.emit(flag)
		stateFlags[flag] = IntStateFlag.new(value)
	else:
		var stateflag:IntStateFlag = stateFlags[flag] as IntStateFlag
		if stateflag.getIntValue() == value:
			return
		stateflag_aboutToDirty.emit(flag)
		stateflag.value = value
	stateflags_dirty.emit()
	stateflag_changed.emit(flag)
	stateflag_set.emit(flag)

## Assign a string value to a flag
func setStringFlag(flag:StringName, value:String = "") -> void:
	if value.is_empty():
		clearFlag(flag)
		return
	# Warn operators
	if Config.debugMode:
		for o in FlagManager.OPERATOR_SYMBOLS:
			if o in flag:
				print("Warning! setStringFlag({flag}={value}) {o} found in flag {flag}. This won't be parsed and probably won't evaluate correctly!".format(
					{flag=flag,value=value,o=o}
				))
	if not stateFlags.get(flag) is StringStateFlag:
		stateflag_aboutToDirty.emit(flag)
		stateFlags[flag] = StringStateFlag.new(value)
	else:
		var stateflag:StringStateFlag = stateFlags[flag] as StringStateFlag
		if stateflag.getStringValue() == value:
			return
		stateflag_aboutToDirty.emit(flag)
		stateflag.value = value
	stateflags_dirty.emit()
	stateflag_changed.emit(flag)
	stateflag_set.emit(flag)

## Set an internal flag. This does not automatically call signals.
func setInternalFlag(flag:StringName) -> void:
	if !internalFlags.has(flag):
		internalFlags[flag] = IntStateFlag.new(1)

## Queue a flag to be set later
func queueFlag(flag:StringName) -> void:
	queuedFlags.append(flag)

## Assign queued flags and clear the queue
func setQueuedFlags() -> void:
	while queuedFlags.size():
		setBoolFlag(queuedFlags.pop_front())

## Clear a flag
func clearFlag(flag:StringName) -> void:
	if !stateFlags.has(flag):
		return
	stateflag_aboutToDirty.emit(flag)
	stateFlags.erase(flag)
	stateflags_dirty.emit()
	stateflag_changed.emit(flag)
	stateflag_cleared.emit(flag)

## Clear an internal flag. This does not automatically call signals
func clearInternalFlag(flag:StringName):
	internalFlags.erase(flag)

## Check if a flag is set
func isFlagSet(flag:StringName) -> bool:
	return _isFlagSet_basic(flag)

## Evaluate a flag expression. See FlagHolder.IS_FLAG_SET_OPERATORS
func isFlagExpressionSet(expression:String) -> bool:
	if expression.is_empty(): return false
	# Check if there's operators present and evaluate those instead
	for opconfig:Dictionary in IS_FLAG_SET_OPERATORS:
		if opconfig.has("split") and opconfig.split in expression:
			var arr = expression.split(opconfig.split,true,1)
			if opconfig.has("fn"):
				return (opconfig.fn as Callable).callv(arr)
		elif opconfig.has("startsWith") and expression.begins_with(opconfig.startsWith):
			if opconfig.has("fn"):
				return (opconfig.fn as Callable).call(expression.trim_prefix(opconfig.startsWith))
	#
	return _isFlagSet_basic(expression)

func _isFlagSet_basic(flag:StringName) -> bool:
	var collections:Array = [stateFlags, internalFlags]
	for collection:Dictionary[StringName, StateFlag] in collections:
		if collection.has(flag):
			return collection[flag].isSet()
	return false

## To be used in `FlagHolder.isFlagExpressionSet`. Compare the string value of a flag
func isFlagEqual(flag:StringName, value:String) -> bool:
	if flag.is_empty(): return false

	# Warn operators
	if Config.debugMode:
		for o in FlagManager.OPERATOR_SYMBOLS:
			if o in flag:
				printerr("Warning! isFlagEqual({flag}={value}) {o} found in flag {flag}. This won't be parsed and probably won't evaluate correctly!".format(
					{flag=flag,value=value,o=o}
				))
	#
	var collections:Array = [stateFlags, internalFlags]
	for collection:Dictionary[StringName, StateFlag] in collections:
		if collection.has(flag):
			return collection[flag].getStringValue() == value
	return not value.is_empty()

## Get the value of a flag as a Variant
func getFlagValue(flag:StringName) -> Variant:
	var f:StateFlag = stateFlags.get(flag)
	if f is StateFlag:
		return f.getValue()
	return null

## Get the value of a flag as an int
func getIntFlagValue(flag:StringName) -> int:
	var f:StateFlag = stateFlags.get(flag)
	if f is StateFlag:
		return f.getIntValue()
	return 0

## Get the value of a flag as a String
func getStringFlagValue(flag:StringName) -> String:
	var f:StateFlag = stateFlags.get(flag)
	if f is StateFlag:
		return f.getStringValue()
	return ""

## Get the int value of a flag
func getTotalCountAmount(flag:StringName) -> int:
	return getIntFlagValue(flag)

## Version of `count` that is used by command manager
func count_command(countSetId:String, key:Variant = null, weight:Variant = null, add := false) -> void:
	# Accept single string with space
	if key == null and " " in countSetId:
		var arr = countSetId.split(" ", false, 3)
		countSetId = arr[0]
		arr.resize(4)
		if (arr[1] as String).is_valid_int(): # Number will be assumed to be weight and key will be blank
			arr.insert(1, "")
		key = arr[1]
		if (!arr[2]) or (arr[2] as String).is_valid_int():
			weight = arr[2] as int if arr[2] else 1
		else:
			printerr("Error! Weight must be a number for command: count {countSetId} {key} {weight}".format({
				countSetId = countSetId,
				key = key,
				weight = arr[2],
			}))
			return
		add = arr[3] == "add"
		if arr[3] and !add:
			print("Warning! Final parameter must literally be \"add\" to work for command: count {countSetId} {key} {weight} {add}".format({
				countSetId = countSetId,
				key = key,
				weight = weight,
				add = arr[3],
			}))
	# Defaults
	if weight == null: weight = 1 as int
	if key == null: key = ""
	count(countSetId, key, weight, add)

## Count a flag with a weight assigned to a key
func count(countSetId:StringName, key:StringName = "", weight:int = 1, add := false) -> void:	
	# Check if the set exists
	if !stateFlags.has(countSetId):
		stateFlags[countSetId] = CountStateFlag.new(defaultThreshold)
	if stateFlags[countSetId] is not CountStateFlag:
		printerr("Error! Count is conflicting with flag ", countSetId)
		return

	var countSet:CountStateFlag = stateFlags[countSetId]

	var wasSet:bool = countSet.isSet()
	stateflag_aboutToDirty.emit(countSetId)
	match key:
		&"threshold":
			countSet.threshold = weight
		_:
			# Set the weight
			if add:
				countSet.addToEntry(key, weight)
			else:
				countSet.setEntry(key, weight)
			# Add to internalFlags for condition testing
			_set_counted_flag(countSetId, key)

	stateflags_dirty.emit()
		
	# Emit events
	stateflag_changed.emit(countSetId)
	var isSetNow = countSet.isSet()
	if not wasSet and isSetNow:
		stateflag_set.emit(countSetId)
	elif wasSet and not isSetNow:
		stateflag_cleared.emit(countSetId)

## Version of `setCountThreshold` that is used by command manager
func setCountThreshold_command(countSetId:String, weight:Variant = null) -> void:
	# Accept single string with space
	if weight == null and " " in countSetId:
		var arr = countSetId.split(" ", false, 2)
		countSetId = arr[0]
		arr.resize(2)
		if (!arr[1]) or (arr[1] as String).is_valid_int():
			weight = arr[1] as int if arr[1] else 1
		else:
			printerr("Error! Weight must be a number for command: threshold {countSetId} {weight}".format({
				countSetId = countSetId,
				weight = arr[1],
			}))
			return
	# Defaults
	if weight == null: weight = 1 as int
	setCountThreshold(countSetId, weight)

## Set a threshold on a count state flag
func setCountThreshold(countSetId:StringName, weight:int = 1) -> void:
	count(countSetId, &"threshold", weight)
		
func _set_counted_flag(countSetId:StringName, key:String) -> void:
	var countedFlag:StringName = "counted_"+countSetId+"_"+key
	stateflag_aboutToDirty.emit(countedFlag)
	if !stateFlags.has(countSetId):
		clearInternalFlag(countedFlag)
	elif (stateFlags[countSetId] as CountStateFlag).isKeySet(key):
		setInternalFlag(countedFlag)
	else:
		clearInternalFlag(countedFlag)
