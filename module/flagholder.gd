extends Node
class_name FlagHolder

signal stateflag_changed(flag)
signal stateflag_set(flag)
signal stateflag_cleared(flag)
signal stateflags_aboutToDirty(flags)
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
var stateFlags:Dictionary:
	set(value):
		stateflags_aboutToDirty.emit(stateFlags.merged(value).keys())
		stateFlags = value

		# Emit the events in all flags to trigger objects
		for flag in stateFlags:
			var isSet = false
			if _isFlagSet_basic(flag): 
				stateflag_set.emit(flag)
				stateflag_changed.emit(flag)
				isSet = true
			if stateFlags[flag] is Dictionary:
				if !isSet: stateflag_changed.emit(flag)
				for k in stateFlags[flag].keys():
					_set_counted_flag(flag,k)
		stateflags_dirty.emit()
		
var tempFlags:Dictionary
var queuedFlags:Array[StringName]
var monitoring:bool = true:
	set(value):
		if stateFlags.is_empty() and tempFlags.is_empty():
			# No need to be dirty if this is just empty
			monitoring = value
		elif value != monitoring:
			stateflags_aboutToDirty.emit(stateFlags.keys())
			monitoring = value
			stateflags_dirty.emit()

var IS_FLAG_SET_OPERATORS:Array[Dictionary] = [
	{
		split = "=",
		fn = func(a, b): return isFlagEqual(a, b)
	},
]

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
	tempFlags.clear()
	queuedFlags.clear()
	stateflags_reset.emit()

## Version of setFlag that is used by command manager
func setFlag_command(flag:String, value:Variant = null, temp:bool = false) -> void:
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

	setFlag(flag, value, temp)

func setFlag(flag:StringName, value:Variant = 1, temp:bool = false) -> void:	
	# Force value to string
	if value is StringName: value = value as String

	# Warn operators
	if Config.debugMode:
		for o in FlagManager.OPERATOR_SYMBOLS:
			if o in flag:
				print("Warning! setFlag({flag}={value}) {o} found in flag {flag}. This won't be parsed and probably won't evaluate correctly!".format(
					{flag=flag,value=value,o=o}
				))
	
	var collection := tempFlags if temp else stateFlags
	if collection.has(flag) and typeof(collection[flag]) == typeof(value) and collection[flag] == value:
		return
	stateflags_aboutToDirty.emit([flag])
	collection[flag] = value
	stateflags_dirty.emit()
	stateflag_changed.emit(flag)
	stateflag_set.emit(flag)
	
func setTempFlag(flag:StringName, value:Variant = null) -> void:
	setFlag(flag,value,true)
	
func queueFlag(flag:StringName) -> void:
	queuedFlags.append(flag)
	
func setQueuedFlags() -> void:
	while queuedFlags.size():
		setFlag(queuedFlags.pop_front())

func clearFlag(flag:StringName, temp:= false) -> void:
	var collection := tempFlags if temp else stateFlags
	if !collection.has(flag):
		return
	stateflags_aboutToDirty.emit([flag])
	collection.erase(flag)
	stateflags_dirty.emit()
	stateflag_changed.emit(flag)
	stateflag_cleared.emit(flag)
	
func clearTempFlag(flag:StringName):
	clearFlag(flag, true)

func isFlagSet(flag:StringName) -> bool:
	return _isFlagSet_basic(flag)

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
	var collections:Array = [stateFlags, tempFlags]
	for collection:Dictionary in collections:
		if collection.has(flag):
			var f = collection[flag]
			if f is Dictionary: # It's a count set. We need to count if it reaches the threshold
				var total:int = 0
				for v in f.values():
					total += v
				return total >= f.threshold*2 # Multiplied by 2 because it counts the threshold itself
			else:
				return f != null # It's a primitive value. Just return it
	return false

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
	var collections:Array = [stateFlags, tempFlags]
	for collection:Dictionary in collections:
		if collection.has(flag):
			var f = collection[flag]
			if f is Dictionary: # It's a count set. We need to count if it reaches the threshold
				# Make this false if this is an expression
				printerr("Warning: {flag} is being compared to {value} when it is a count flag! This will always be false!".format({
					flag=flag,value=value,
				}))
				return false
			else:
				# Check case-insensitive because flags (including expressions) are lowercased in dialogue conditions
				return f == value
	return false
	
func getFlagValue(flag:StringName) -> Variant:
	var f:Variant = stateFlags.get(flag)
	return (
		getTotalCountAmount(flag) if f is Dictionary
		else f
	)
	
func getIntFlagValue(flag:StringName) -> int:
	var result:Variant = getFlagValue(flag)
	if result is int or result is float:
		return int(result)
	return 0

func getTotalCountAmount(flag:StringName) -> int:
	var f = stateFlags.get(flag)
	if f:
		if f is Dictionary:
			# Count the total
			var total:int = 0
			for v in f.values():
				total += v
			return total - f.threshold # Subtracted because it counts the threshold itself
		else:
			return getIntFlagValue(flag)
	return 0

func count_command(countSetId:StringName, key = null, weight = null, add := false) -> void:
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

func count(countSetId:StringName, key:StringName = "", weight:int = 1, add := false) -> void:	
	# Check if the set exists
	if !stateFlags.has(countSetId):
		stateFlags[countSetId] = {threshold = defaultThreshold}
	var countSet = stateFlags[countSetId]
	if countSet is not Dictionary:
		printerr("Error! Count is conflicting with flag ", countSetId)
		return
	
	# Set the weight
	var wasSet:bool = _isFlagSet_basic(countSetId)
	stateflags_aboutToDirty.emit([countSetId])
	if countSet.has(key) and add:
		countSet[key] += weight
	else:
		countSet[key] = weight
		
	# Add to tempFlags for condition testing
	_set_counted_flag(countSetId, key)
	stateflags_dirty.emit()
		
	# Emit events
	stateflag_changed.emit(countSetId)
	var isSetNow = _isFlagSet_basic(countSetId)
	if not wasSet and isSetNow:
		stateflag_set.emit(countSetId)
	elif wasSet and not isSetNow:
		stateflag_cleared.emit(countSetId)
		
func _set_counted_flag(countSetId:String, key:String) -> void:
	if key == "threshold": return
	var countedFlag = "counted_"+countSetId+"_"+key
	if !stateFlags.has(countSetId):
		clearTempFlag(countedFlag)
	elif stateFlags[countSetId][key] > 0:
		setTempFlag(countedFlag)
	else:
		clearTempFlag(countedFlag)
	
