class_name Board extends TileMapLayer

@onready var PIECE_SCENE:PackedScene = load("res://object/piece.tscn")
@onready var LINENUMBER_SCENE:PackedScene = load("res://ui/linenumber.tscn")
@onready var ACTIVATEDTILE_SCENE:PackedScene = load("res://object/activatedtile.tscn")

const BOUNDS := Rect2i(0, 0, 10, 20)
const SPAWN_POINT := BOUNDS.position + Vector2i(BOUNDS.size.x / 2, 0)
var DANGER_ZONE := BOUNDS.grow_individual(-2, 0, -2, -17)
var ALLOW_GRAVITY_DROP:bool = true # TODO: Make an option
var OPACITY_REDUCTION_PER_GHOST:float = 1/3 # 
var MAX_PIECES:int = 8
var EFFECT_IMPATIENCE_NUM_PIECES_TO_SPAWN:int = 2
var EFFECT_WEB_NUM_TO_SPAWN:int = 3
var EFFECT_WEB_BOUNDS := BOUNDS.grow_individual(0, -8, 0, -1)
var DELAYED_EFFECT_CONTEXT_DURATION:float = 1.3
var TOUCH_DRAG_HARD_DROP_SPEED:float = 3000 # Pixels per second you must drag to hard drop

static var ACTIVE_TILE_ATLAS_ROW:int = 0
static var SET_TILE_ATLAS_ROW:int = 1
static var BACKGROUND_TILE_ATLAS_COORD:Vector2i = Vector2i(1,2)

@export var previewStorage:PieceStorage:
	set(value):
		if previewStorage == value: return
		if previewStorage and previewStorage.storageSlots_updated.is_connected(fillPreview):
			previewStorage.storageSlots_updated.disconnect(fillPreview)
		previewStorage = value
		if previewStorage and not previewStorage.storageSlots_updated.is_connected(fillPreview):
			previewStorage.storageSlots_updated.connect(fillPreview)

@export var holdStorage:PieceStorage:
	set(value):
		if holdStorage == value: return
		if holdStorage and holdStorage.slot_triggered.is_connected(hold):
			holdStorage.slot_triggered.disconnect(hold)
		holdStorage = value
		if holdStorage and not holdStorage.slot_triggered.is_connected(hold):
			holdStorage.slot_triggered.connect(hold)

@onready var activatedTileHandler:ActivatedTileHandler = $ActivatedTileHandler
@onready var focusCamera:Camera2D = $FocusCamera
@onready var backgroundTileMap:TileMapLayer = $Background/IrregularTileMap

var activePieces:Array[Piece] = []
var entities:Array[Piece] = []

var clearingChunks:Array[ClearingChunk] = []
var isGameOver:bool = false:
	set(value):
		isGameOver = value
		if flagHolder:
			if value:
				flagHolder.setBoolFlag("gameover")
			else:
				flagHolder.clearFlag("gameover")
var sendDeathOnRestart:bool = false
var boardIsFresh:bool = true
var hasOfflineDeath:bool = false
var lineNumberLabels:Array[Label] = []
var tileSpaces:Dictionary[Vector2i, TileSpace] = {} ## Tile spaces mapped to real coordinates
var temp_tileSpaces:Dictionary[Vector2i, TileSpace] = {} ## Temporary tile spaces that extend "in between" acts
var boardObjectLookup:Dictionary[int, BoardObjectContext] ## StateBoardObject index to BoardObjectContext
var temp_boardObjectLookup:Dictionary[DracominoHandler.StateBoardObject, BoardObjectContext] ## StateBoardObject to BoardObjectContext
var linesCleared:int = 0:
	set(value):
		linesCleared = value
		if flagHolder: flagHolder.count("lines_cleared", "board", linesCleared)
		linesCleared_updated.emit(linesCleared)
var flagHolder:FlagHolder
var effectHandler:EffectHandler
var touchState:DracominoUtil.TouchState = DracominoUtil.TouchState.new()
var upsidedownRows:bool = false

var _lastHeldPieceContext:DracominoHandler.PieceContext ## For deathlink message context; TODO: Obsolete

var _linemappings:Dictionary[int, int] = {} ## Line mappings as reported by DracominoHandler. May end early
var lineMappings_local:Dictionary[int, int] = {} ## Local line mappings that extend to the full board
var _lineoffsets:Dictionary[int, int] = {}
var _missinglines:Dictionary[int, bool] = {}
var _currentLineSet:Dictionary[int, bool] = {} ## Set of lines that is present in the current line mappings

var rowOffsets:Dictionary[int, int] = {}
var rowEnds:Dictionary[int, int] = {}

var _waitingForPieceToGetOutOfTopRow:Piece = null
var _lineoffset_random:RandomNumberGenerator = RandomNumberGenerator.new()
var _lineoffset_randomSaveState:int = _lineoffset_random.state

signal lines_cleared(lines:Array) # TODO: Replace with line_cleared
signal line_cleared(line:int)
signal linesCleared_updated(num:int)
signal game_over_earned()
signal game_started()
signal pieces_requested(callback:Callable, num:int)
signal item_pickedup(state:DracominoHandler.StateBoardObject)
signal deathlink_earned(deathContext:DracominoUtil.DeathContext)
signal activePieces_changed()
signal effect_activated(item:DracominoHandler.StateItem) ## Relayed from EffectHandler

class BoardObjectContext:
	signal destroyed()
	var state:DracominoHandler.StateBoardObject
	var index:int:
		get:
			return state.index if state else -1
	var node:Node2D
	var temporary:bool = false
	
	func _init(_state:DracominoHandler.StateBoardObject) -> void:
		state = _state
		temporary = state.index < 0
		
	func destroy(): ## Prepare this context for deletion
		reset()
		if state:
			destroyed.emit()
			state = null
	
	func reset(): ## Clean up for a reset
		if node:
			node.queue_free()
			node = null
	
	func getBoardObject() -> BoardObject: ## Return node but casted as BoardObject if applicable
		if node is BoardObject:
			return node as BoardObject
		return null

class TileSpace: ## Context object for tile space and all board objects occupying it
	var coordinates:Vector2i
	var objects:Dictionary[int, BoardObjectContext]
	var temporaryObjects:Dictionary[DracominoHandler.StateBoardObject, BoardObjectContext]
	var allObjects:Array[BoardObjectContext]:
		get:
			var arr:Array[BoardObjectContext] = []
			arr.append_array(objects.values())
			arr.append_array(temporaryObjects.values())
			return arr

	func _init(_coord:Vector2i) -> void:
		coordinates = _coord
		
	func addObject(ctx:BoardObjectContext) -> void: ## Add an object context to this tile space
		if ctx.index >= 0:
			if not objects.has(ctx.index):
				objects[ctx.index] = ctx
				ctx.destroyed.connect(_on_object_destroyed.bind(ctx), CONNECT_ONE_SHOT)
		else:
			if ctx.state and not temporaryObjects.has(ctx.state):
				temporaryObjects[ctx.state] = ctx
				ctx.destroyed.connect(_on_temporaryObject_destroyed.bind(ctx), CONNECT_ONE_SHOT)

	func destroy(): ## Destroy all objects in this tile space cleanly
		for ctx:BoardObjectContext in allObjects:
			# Disconnect signal because we'll clean it up all at once
			if ctx.destroyed.is_connected(_on_object_destroyed):
				ctx.destroyed.disconnect(_on_object_destroyed)
			if ctx.destroyed.is_connected(_on_temporaryObject_destroyed):
				ctx.destroyed.disconnect(_on_temporaryObject_destroyed)
			ctx.destroy()
		objects.clear()
		temporaryObjects.clear()

	func reset(): ## Clean up for a reset
		for ctx:BoardObjectContext in allObjects:
			ctx.reset()
	
	func hasObjects() -> bool: ## Are board objects occupying this tile?
		return not objects.is_empty() or not temporaryObjects.is_empty()

	func willLockPieceOnTouch() -> bool: ## Will this tile make a piece lock when touched? 
		for ctx:BoardObjectContext in allObjects:
			var bo:BoardObject = ctx.getBoardObject()
			if bo and bo.lockPieceOnTouch:
				return true
		return false

	func _on_object_destroyed(ctx:BoardObjectContext): ## Remove an object from array
		objects.erase(ctx.index)

	func _on_temporaryObject_destroyed(ctx:BoardObjectContext): ## Remove a temporary object from array
		assert(ctx.state != null, "State should not be null")
		temporaryObjects.erase(ctx.state)

class ClearingChunk:
	signal completed()
	signal tile_shattered(cell:Vector2i)
	var row:int
	var tilesToActivate:Array[Vector2i]
	var mappedLine:int
	static var flip:bool = false
	func _init(_row:int, _offset:int = 0) -> void:
		row = _row
		var arr:Array = range(BOUNDS.position.x, BOUNDS.end.x).map(func(x): return Vector2i(x + _offset, row))
		if flip: arr.reverse() # Make alternating chunks flip
		flip = !flip
		tilesToActivate.append_array(arr)
		mappedLine = BOUNDS.end.y - row - 1
	func pushDownOrUp(amount:int = 1) -> void: ## Remap data when rows get pushed down; 1 is down, -1 is up
		row += amount
		for i in range(tilesToActivate.size()):
			tilesToActivate[i].y += amount
		mappedLine -= amount

class PieceMovement:
	var board:Board
	var direction:Vector2i
	var blocked:bool = false
	var clump:Array[Piece] = []
	var lockedPieces:Array[Piece] = []

	func _init(_board:Board, _direction:Vector2i) -> void:
		board = _board
		direction = _direction
	
	func forceShoveOtherPieces(piece:Piece) -> void:
		var lowerPieces:Array[Piece] = []
		for activePiece:Piece in board.activePieces:
			if activePiece == piece:
				break
			lowerPieces.append(activePiece)
		for lowerPiece:Piece in board.activePieces.duplicate():
			if lowerPiece != piece and lowerPiece.moveLock:
				nudgePiece(piece.globalCells, lowerPiece)
				if blocked:
					# Can't move, so lock pieces, and instantly lose
					board.lockPiece(piece)
					board.lockPiece(lowerPiece)
	
	func nudgePiece(occupiedCells:Array[Vector2i], piece:Piece) -> void: ## Attempt to move piece below cells
		for cell:Vector2i in occupiedCells:
			if piece.globalCells.has(cell):
				tryMovePiece(piece, Piece.MOVEMENT.FORCED_SHOVE)
				if board.activePieces.has(piece) and not blocked:
					var pm:PieceMovement = PieceMovement.new(board, direction)
					pm.nudgePiece(occupiedCells, piece)
				return

	func addPieceToClump(piece:Piece, movementType:int) -> void:
		if clump.has(piece):
			return
		clump.append(piece)
		var translatedCells := Board.getCellsDifference(Board.getTranslatedCells(piece.globalCells, direction), piece.globalCells)
		
		# Check if clump is blocked
		if isMovementBlockedByBounds(translatedCells):
			blocked = true
			lockedPieces.append(piece)
		
		# Check if temporarily blocked by clearing line
		if not blocked and isMovementBlockedByAnimation(translatedCells):
			blocked = true

		# If not blocked, clump other pieces that are in the way
		if not blocked:
			var unclumpedPieces:Array[Piece] = []
			for activePiece:Piece in board.activePieces:
				if not clump.has(activePiece) and activePiece.collidible:
					unclumpedPieces.append(activePiece)
			var canShove:bool = true
			if piece.moveLock or movementType == Piece.MOVEMENT.FORCED_SHOVE:
				canShove = true
			else:
				match movementType:
					Piece.MOVEMENT.HORIZONTAL: 
						if not FlagManager.isFlagSet("horizontal_shove"):
							canShove = false
					Piece.MOVEMENT.SOFT_DROP, Piece.MOVEMENT.SOFT_DROP_LOCK:
						if not FlagManager.isFlagSet("vertical_shove"):
							canShove = false
			
			for unclumpedPiece:Piece in unclumpedPieces:
				if not clump.has(unclumpedPiece): # Be absolutely certain this hasn't been clumped already (needed?)
					for cell:Vector2i in translatedCells:
						if unclumpedPiece.globalCells.has(cell):
							if canShove or unclumpedPiece.momentumPhysics:
								addPieceToClump(unclumpedPiece, Piece.MOVEMENT.FORCED_SHOVE)
								if piece.moveLock:
									unclumpedPiece.fallDirection = piece.fallDirection
							else:
								blocked = true
							break

	func isMovementBlockedByBounds(translatedCells:Array[Vector2i]) -> bool:
		return not board.areCellsOpen(translatedCells, [], true)

	func isMovementBlockedByAnimation(translatedCells:Array[Vector2i]) -> bool:
		# Prevent going through activated lines
		if direction == Vector2i.DOWN:
			var lowestY:int = BOUNDS.position.y
			for cell in translatedCells:
				if cell.y > lowestY:
					lowestY = cell.y
			if board.isRowClearing(lowestY):
				return true
		return false

	func tryMovePiece(piece:Piece, movementType:int) -> bool: ## false = unblocked; true = blocked
		addPieceToClump(piece, movementType)
		var hasLockedPiece:bool = false
		for lockedPiece:Piece in lockedPieces:
			if tryLockPiece(lockedPiece, movementType):
				hasLockedPiece = true
		
		for clumpedPiece:Piece in clump:
			if direction == piece.fallDirection and piece != clumpedPiece and (hasLockedPiece or not blocked):
				clumpedPiece.restartGravityTimer()
			if not blocked:
				clumpedPiece.collidible = true # Allow collision now that we know it's in a free space
				clumpedPiece.move(direction)
				if clumpedPiece.momentumPhysics: clumpedPiece.momentumDirection = direction
				if clumpedPiece == board.getCameraFocus():
					board.focusCamera.global_position = clumpedPiece.global_position
		if not blocked:
			board.tryToMakePiecesCollible()
			board.checkIfWaitingToChooseNewFocusPiece()
			match movementType:
				Piece.MOVEMENT.HORIZONTAL:
					SoundManager.play("move")
				Piece.MOVEMENT.SOFT_DROP, Piece.MOVEMENT.SOFT_DROP_LOCK:
					SoundManager.play("move_down")
		if blocked:
			piece.momentumDirection = Vector2i.ZERO
		return blocked
	
	func tryLockPiece(piece:Piece, movementType:int) -> bool: ## Return true on locked
		# Make pieces change direction during a riptide
		if direction == Vector2i.DOWN and FlagManager.isFlagSet("effect_riptide"):
			piece.fallDirection = Vector2i.LEFT
			piece.hardDrop()
			return false
		# Lock if not changing direction
		if direction == piece.fallDirection:
			# Lock piece
			match movementType:
				Piece.MOVEMENT.HARD_DROP, Piece.MOVEMENT.SHOVE, Piece.MOVEMENT.FORCED_SHOVE:
					board.lockPiece(piece)
					board.checkIfLandedOnEntity(piece, movementType)
					SoundManager.play("harddrop")
					return true
				Piece.MOVEMENT.SOFT_DROP:
					if FlagManager.isFlagSet("lock_delay"):
						piece.lockDelayed = true
					else:
						board.lockPiece(piece)
						board.checkIfLandedOnEntity(piece, movementType)
						SoundManager.play("drop")
						return true
				Piece.MOVEMENT.GRAVITY:
					if FlagManager.isFlagSet("lock_delay"):
						piece.gravityLockDelayed = true
					else:
						board.lockPiece(piece)
						board.checkIfLandedOnEntity(piece, movementType)
						SoundManager.play("drop")
						return true
				Piece.MOVEMENT.FALL:
					pass
				_:
					board.lockPiece(piece)
					board.checkIfLandedOnEntity(piece, movementType)
					SoundManager.play("drop")
					return true
		return false

var inputTimer:ActivityTimer ## For death context
var pieceTimer:ActivityTimer ## For death context
var syncTimer:ActivityTimer ## For animation syncing

@onready var holdSlotCycleTimer:Timer = $HoldSlotCycleTimer

#===== Static Functions ======
static func getTranslatedCells(cells:Array[Vector2i], offset:Vector2i) -> Array[Vector2i]:
	var ret:Array[Vector2i] = []
	ret.append_array(cells.map(func(cell:Vector2i): return cell + offset))
	return ret

static func mergeCells(destination:Array[Vector2i], cells:Array[Vector2i]) -> void:
	for cell in cells:
		if not destination.has(cell):
			destination.append(cell)

static func getCellsDifference(cells:Array[Vector2i], subtracted:Array[Vector2i]) -> Array[Vector2i]:
	var newCells = cells.duplicate()
	for cell:Vector2i in subtracted:
		newCells.erase(cell)
	return newCells

static var _boardObjectSceneCache:Dictionary[StringName, PackedScene]
static func createBoardObject(objectName:String) -> Node2D: ## Instantiates a board object from res://object/boardobject/
	# TODO: Temporary debug webs
	if FlagManager.isFlagSet("replace_coins_with_web"):
		objectName = &"web"
	#
	# Since this can be done hundreds a time in a frame, cache the resources loaded
	var packedScene:PackedScene = _boardObjectSceneCache.get(objectName)
	if not packedScene:
		var objectScenePath:String = "res://object/boardobject/%s.tscn"%objectName
		if not ResourceLoader.exists(objectScenePath):
			printerr("Board.createBoardObject error: %s not found"%objectScenePath)
			objectScenePath = "res://object/boardobject/error.tscn"
		packedScene = load(objectScenePath)
		_boardObjectSceneCache[objectName] = packedScene
	
	var node:Node = packedScene.instantiate()
	if node is BoardObject:
		(node as BoardObject).objectName = objectName
	if node is Node2D:
		# Attach a flag holder to the board object so we can keep track of how many is on the board
		var fh:FlagHolder = FlagHolder.new(FlagHolder.PRIORITY.OBJECT)
		fh.count("boardobjects_active_"+objectName, "active", 1)
		fh.count("boardobjects_active", "active", 1)
		node.add_child(fh)

		return node as Node2D
	
	printerr("Board.createBoardObject error: %s is not a Node2D"% packedScene.resource_path)
	node.queue_free()
	return null

#===== Virtuals ======
func _ready():
	# Set up flag holder
	resetFlagHolder()
	# Set up effect handler
	effectHandler = EffectHandler.new()
	add_child(effectHandler)
	effectHandler.effect_activated.connect(effect_activated.emit)
	effectHandler.effect_activated.connect(_on_effected_activated)
	_on_versusMode_setting_changed()
	SignalBus.getSignal("stateflag_changed", "versus_mode").connect(_on_versusMode_setting_changed)
	# Set up input timers
	inputTimer = ActivityTimer.new(); add_child(inputTimer)
	inputTimer.afk_threshold = 10.0
	pieceTimer = ActivityTimer.new(); add_child(pieceTimer)
	# Set up sync timer
	syncTimer = ActivityTimer.new(); add_child(syncTimer)
	syncTimer.pausable = true
	
	Archipelago.connected.connect(_on_connected)
	SignalBus.getSignal("restartGame").connect(resetGame)
	SignalBus.getSignal("deathOnRestart_enabled").connect(set.bind("sendDeathOnRestart", true))
	SignalBus.getSignal("deathOnRestart_disabled").connect(set.bind("sendDeathOnRestart", false))
	SignalBus.getSignal("stateflag_changed", "shapes").connect(_on_newPieceObtained, CONNECT_DEFERRED)
	activePieces_changed.connect(_on_activePieces_changed)
	var mode:Mode = DracominoUtil.getParentMode(self)
	if mode:
		mode.mode_enabled.connect(_on_mode_enabled)
	# Effect signals
	SignalBus.getSignal("effect_impatience").connect(_on_effect_impatience)
	SignalBus.getSignal("effect_web").connect(_on_effect_web)
	SignalBus.getSignal("boardeffect_queued").connect(_on_boardeffect_queued)
	## Reset when changing irregular board and webs
	SignalBus.getSignal("stateflag_changed", "irregular_board").connect(resetGame)
	SignalBus.getSignal("stateflag_changed", "replace_coins_with_web").connect(resetGame)
	# Generate line offsets
	_generateLineOffsets()
	for i:int in range(BOUNDS.end.y):
		# Make line numbers labels
		var _row:int = BOUNDS.end.y-i
		var scn:Node2D = LINENUMBER_SCENE.instantiate()
		var label:Label = scn.get_node("Label") as Label
		lineNumberLabels.append(label)
		label.text = str(i + 1)
		scn.position = map_to_local(Vector2i(BOUNDS.position.x, _row))
		$LineNumberBar.add_child(scn)
	# Temp signal for upsidedown mode
	SignalBus.getSignal("stateflag_set", "upsidedown_rows").connect(set.bind("upsidedownRows", true))
	SignalBus.getSignal("stateflag_cleared", "upsidedown_rows").connect(set.bind("upsidedownRows", false))
	SignalBus.getSignal("stateflag_changed", "upsidedown_rows").connect(resetGame)

#===== Functions ======
var _is_irregular_board:bool = false
func _generateLineOffsets(): ## TODO: TEMPORARY FUNCTION
	if FlagManager.isFlagSet("irregular_board"):
		_is_irregular_board = true
		# Create line offsets
		_lineoffset_random.state = _lineoffset_randomSaveState
		var _line:int = 0
		while _line < FlagManager.getIntFlagValue("goal") + 20:
			var segmentSize:int = _lineoffset_random.randi_range(1,3)
			var _offset:int = _lineoffset_random.randi_range(-2, 2)
			for i:int in range(_line, _line + segmentSize):
				_lineoffsets[i] = _offset
			_line += segmentSize
	else:
		_is_irregular_board = false
		_lineoffsets.clear()

func resetFlagHolder():
	if flagHolder: flagHolder.queue_free()
	flagHolder = FlagHolder.new(FlagHolder.PRIORITY.LEVEL)
	FlagManager.HANDLERS.LEVEL.setAsFlagHolder(flagHolder)
	add_child(flagHolder)

func getFocusPiece() -> Piece:
	for piece in activePieces:
		if piece.isFocus:
			return piece
	return null

func getCameraFocus() -> Piece:
	for piece in activePieces:
		if piece.isFocus or piece.isHardDropped:
			return piece
	return null

func chooseNewFocusPiece(requestIfNone:bool = false) -> void:
	touchState.reset()
	var focusPiece:Piece = null
	for piece in activePieces:
		if not piece.moveLock and not piece.placed and not focusPiece:
			piece.isFocus = true
			focusPiece = piece
			# Make focus camera follow with a bit of a delay
			if piece == getCameraFocus():
				var tween:Tween = piece.create_tween()
				var delay:float = 1.0 if clearingChunks.size() else 0.5
				tween.tween_callback(focusCamera.set.bind("global_position", piece.global_position)).set_delay(delay)
				piece.movement_requested.connect(tween.kill.unbind(3), CONNECT_ONE_SHOT)
		else:
			piece.isFocus = false
	if requestIfNone and not focusPiece:
		requestPiece(true)

func countNonlockedPieces() -> int:
	var num = activePieces.reduce(
		func(accum:int, piece:Piece):
			return accum + (0 if piece.moveLock else 1),
			0
		)
	return num

func processClearingChunk(chunk:ClearingChunk) -> void:	
	chunk.tile_shattered.connect(set_cell)
	activatedTileHandler.activateChunk(chunk, 
		func():					
			clearingChunks.erase(chunk)
			chunk.completed.emit()
			pushRows(chunk)
			lines_cleared.emit([getAdjustedRow(chunk.mappedLine)])
			line_cleared.emit(getAdjustedRow(chunk.mappedLine))
			if not clearingChunks.size():
				checkForEvent(["line_clear"])
	)

func checkForEvent(context:Array[StringName] = []):
	# Check if this will block next spawn before triggering it
	var isBlockingSpawn:bool = effectHandler.willBlockRequestPiece(effectHandler.getNextValidBufferedEffect(context))
	effectHandler.tryToTriggerNextEffect(context)
	if not isBlockingSpawn:
		requestPiece()
	# TODO: I can't tell if this is actually blocking spawns, but seems redundant with the puzzle mode check anyway

func requestPiece(allowMultiplePieces:bool = false):
	if (
		isGameOver # Obviously don't make pieces when game over'd
		or activePieces.size() > MAX_PIECES # No making pieces when the max is reached
		or (countNonlockedPieces() and not allowMultiplePieces) # No making multiple pieces if disallowed
		or FlagManager.getStringFlagValue("mode") != "puzzle" # No making pieces when blocked, usually by fishing
	):
		return
	if effectHandler.hasValidBufferedEvent():
		if clearingChunks.size():
			return
		checkForEvent()
		return

	# Try to trigger board effect if valid
	var boardEffect:EffectHandler.BoardEffect = EffectHandler.tryToTriggerNextBoardEffect(self)
	if boardEffect and boardEffect.makesPiece:
		# Cancel piece since we spawned one
		return
	
	# Try to spawn delayed thing
	var tween:Tween = effectHandler.create_tween()
	tween.tween_callback(effectHandler.tryToTriggerNextEffect.bind(["delayed"] as Array[StringName]))\
	.set_delay(DELAYED_EFFECT_CONTEXT_DURATION/Config.getSetting("gravity", 1.0))
	game_started.connect(tween.kill)

	fillPreview(2) # Generate one extra because we're gonna use it, and another so gravity drop can work
	if clearingChunks.size() or (activePieces.size() and activePieces[0].moveLock):
		var nextPiece = previewStorage.nextPiece()
		if not nextPiece or not canSafelySpawnPiece(nextPiece):
			return
	var poppedPiece:Piece
	if previewStorage:
		poppedPiece = previewStorage.popPiece()
	if poppedPiece:
		print("Spawned {pieceName} from {sender}'s {location} in {game}".format({
			pieceName = poppedPiece.prettyName,
			sender = "self" if poppedPiece.stateItem.isLocal else str(poppedPiece.stateItem.senderName),
			location = poppedPiece.stateItem.locationName,
			game = poppedPiece.stateItem.gameName,
		}))
		spawnPiece(poppedPiece)
		var onSpawnEffect:DracominoHandler.StateItem = poppedPiece.attachedEffects.get("on_spawn")
		if onSpawnEffect: effectHandler.tryToTriggerEffect(onSpawnEffect)
		# Check for any queued board effects for on_spawn
		EffectHandler.tryToTriggerNextBoardEffect(self, ["on_spawn"])

func fillPreview(buffer:int = 0): ## This functions usually leads into createPiece being called, if there's pieces available
	if isGameOver: return

	var availableSpace:int = 0
	if previewStorage: availableSpace += previewStorage.getAvailableSpace(buffer)

	if availableSpace <= 0: return

	pieces_requested.emit(createPiece, availableSpace)

func createPiece(pieceContext:DracominoHandler.PieceContext) -> void:
	if pieceContext.name.is_empty():
		return

	# Look for a special scene for this before making a generic one
	var pieceScene:PackedScene = PIECE_SCENE
	var respath:String = "res://object/piece_"+pieceContext.stateItem.data.internalName+".tscn"
	if ResourceLoader.exists(respath):
		var res:Resource = load(respath)
		if res is PackedScene:
			pieceScene = res
		else:
			printerr("Board.createPiece: %s is not PackedScene"%respath)

	var piece:Piece = pieceScene.instantiate()
	piece.setPiece(pieceContext)
	add_child(piece)
	game_started.connect(piece.queue_free)
	
	if previewStorage and not pieceContext.instantSpawn:
		previewStorage.pushPiece(piece, true)
	else:
		spawnPiece(piece)

func spawnPiece(piece:Piece):
	if not activePieces.has(piece):
		activePieces.append(piece)
		piece.movement_requested.connect(_on_Piece_movement_requested)
		piece.new_cells_requested.connect(_on_Piece_new_cells_requested)
		piece.moved.connect(_on_Piece_moved)
		piece.ghost_cells_requested.connect(_on_Piece_ghost_cells_requested)
		piece.focus_lost.connect(_on_Piece_focus_lost.bind(piece))
		piece.trap_activated.connect(effect_activated.emit)
		piece.tree_exiting.connect(_on_Piece_tree_exiting.bind(piece))
		piece.makeActive()
		piece.currentPosition = SPAWN_POINT + piece.origin + Vector2i(rowOffsets.get(SPAWN_POINT.y, 0), 0)
		pieceTimer.reset()
		placeOnHighestRow(piece)
		if not checkForFailure(piece):
			activePieces_changed.emit()
			if piece == getCameraFocus():
				focusCamera.global_position = piece.global_position
			if piece.isFocus:
				forceShoveOtherPiecesDown(piece)
			else:
				placeAboveOtherPieces(piece)
				sortActivePieces()
			tryToMakePiecesCollible()

func deletePiece(piece:Piece): ## Remove a piece without emitting activePieces_changed
	if piece.focus_lost.is_connected(_on_Piece_focus_lost):
		piece.focus_lost.disconnect(_on_Piece_focus_lost)
	activePieces.erase(piece)
	piece.queue_free()

func hold(index:int = -1):
	var piece:Piece = getFocusPiece()
	if piece and (piece.moveLock or piece.holdLock):
		# Don't hold if hard dropping or hold-locked
		return
	if holdStorage:
		var succeeded:bool = piece != null
		var popped:Piece
		if piece:
			piece.holdLock = true # Prevent from being held again
			# Cleanup
			if piece.movement_requested.is_connected(_on_Piece_movement_requested):
				piece.movement_requested.disconnect(_on_Piece_movement_requested)
			if piece.new_cells_requested.is_connected(_on_Piece_new_cells_requested):
				piece.new_cells_requested.disconnect(_on_Piece_new_cells_requested)
			if piece.moved.is_connected(_on_Piece_moved):
				piece.moved.disconnect(_on_Piece_moved)
			if piece.ghost_cells_requested.is_connected(_on_Piece_ghost_cells_requested):
				piece.ghost_cells_requested.disconnect(_on_Piece_ghost_cells_requested)
			if piece.focus_lost.is_connected(_on_Piece_focus_lost):
				piece.focus_lost.disconnect(_on_Piece_focus_lost)
			if piece.trap_activated.is_connected(effect_activated.emit):
				piece.trap_activated.disconnect(effect_activated.emit)
			if piece.tree_exiting.is_connected(_on_Piece_tree_exiting):
				piece.tree_exiting.disconnect(_on_Piece_tree_exiting)
			popped = holdStorage.pushPiece(piece, false, index)
			activePieces.erase(piece)
			piece.startBeamEffect()
		else:
			popped = holdStorage.popPiece(index)
		if popped:
			succeeded = true
			spawnPiece(popped)
		else:
			requestPiece(true)
		if succeeded:
			activePieces_changed.emit()
			SoundManager.play("hold")

func isTileFilled(cell:Vector2i) -> bool:
	return get_cell_source_id(cell) != -1

func isTileOccupied(cell:Vector2i) -> bool:
	var isFilled:bool = isTileFilled(cell)
	if isFilled: return true
	for ent:Piece in entities:
		if ent.globalCells.has(cell):
			return true
	return false

func getOccupyingEntities(cells:Array[Vector2i]) -> Array[Piece]: ## Get all entities intersecting cells
	var ret:Array[Piece] = []
	for ent:Piece in entities:
		for cell:Vector2i in cells:
			if ent.globalCells.has(cell):
				ret.append(ent)
				break
	return ret

func placeOnHighestRow(piece:Piece):
	var greatestY:int = 0
	for cell in piece.globalCells:
		if greatestY < cell.y:
			greatestY = cell.y
	if greatestY > 0:
		# If reach below top-most row, nudge up
		piece.move(Vector2i.UP)
		placeOnHighestRow(piece)

func getCellsTranslatedOntoHighestRow(cells:Array[Vector2i]) -> Array[Vector2i]:
	var greatestY:int = 0
	for cell in cells:
		if greatestY < cell.y:
			greatestY = cell.y
	if greatestY > 0:
		# If reach below top-most row, nudge up
		cells = getTranslatedCells(cells, Vector2i.UP)
		return getCellsTranslatedOntoHighestRow(cells)
	return cells

func placeRandomHorizontally(piece:Piece):
	var rect:Rect2i
	rect.position = piece.currentPosition
	for cell:Vector2i in piece.globalCells:
		rect = rect.expand(cell)
	piece.move(Vector2i(randi_range(-rect.position.x, BOUNDS.end.x-rect.end.x-1),0))

func placeAboveOtherPieces(piece:Piece):
	placeRandomHorizontally(piece)
	for cell:Vector2i in piece.globalCells:
		for activePiece:Piece in activePieces:
			if activePiece != piece and not activePiece.moveLock:
				if activePiece.globalCells.has(cell):
					piece.move(Vector2i.UP)
					placeAboveOtherPieces(piece)
					return

func forceShoveOtherPiecesDown(piece:Piece):
	var pm:PieceMovement = PieceMovement.new(self, Vector2i.DOWN)
	pm.forceShoveOtherPieces(piece)

func tryMovePiece(piece:Piece, direction:Vector2i, movementType:int) -> bool: ## false = unblocked; true = blocked
	var pm:PieceMovement = PieceMovement.new(self, direction)
	return pm.tryMovePiece(piece, movementType)

func checkIfLandedOnEntity(piece:Piece, movement:int) -> void: ## Send signals to pieces landed on
	var belowCells:Array[Vector2i] = getCellsDifference(getTranslatedCells(piece.globalCells, piece.fallDirection), piece.globalCells)
	for ent:Piece in entities:
		for cell in belowCells:
			if ent.globalCells.has(cell):
				ent.getLandedOnBy(piece, movement)

func tryToMakePiecesCollible() -> void: ## Check if all noncollible pieces are in a free space to turn them collidible
	for piece:Piece in activePieces:
		if not piece.collidible and getCollidingPiece(piece.globalCells, piece) == null:
			piece.collidible = true

func checkIfWaitingToChooseNewFocusPiece() -> void: ## Wait for a dropped piece to get out the way before spawning a new one
	if not _waitingForPieceToGetOutOfTopRow:
		return
	for piece:Piece in activePieces:
		if isPieceOnTopRow(piece):
			return
	if is_instance_valid(_waitingForPieceToGetOutOfTopRow):
		chooseNewFocusPiece(
			_waitingForPieceToGetOutOfTopRow.isSlowDropped
			or not effectHandler.willBlockRequestPiece(_waitingForPieceToGetOutOfTopRow.attachedEffects.get("on_lock"))
		)
	else:
		chooseNewFocusPiece(true)

	_waitingForPieceToGetOutOfTopRow = null

func sortActivePieces():
	activePieces.sort_custom(
		func(a:Piece, b:Piece):
			if a.isFocus: return true
			if b.isFocus: return false
			if a.moveLock and not b.moveLock:
				return true
			if b.moveLock and not a.moveLock:
				return false
			return a.currentPosition.y >= b.currentPosition.y
	)

func checkForFailure(piece:Piece) -> bool:
	for cell in piece.globalCells:
		if isTileOccupied(cell):
			# Trigger game over
			var deathContext := DracominoUtil.DeathContext.new(
				"TOP_NO_INPUT" if inputTimer.isAFK() else "TOP",
				piece.context
			)
			gameOver(deathContext)
			return true
	return false

func canSafelySpawnPiece(piece:Piece) -> bool:
	if not piece: return false
	var cells:Array[Vector2i] = getCellsTranslatedOntoHighestRow(
		getTranslatedCells(piece.localCells, SPAWN_POINT + piece.origin + Vector2i(rowOffsets.get(SPAWN_POINT.y, 0), 0))
	)
	for cell in cells:
		if isTileOccupied(cell):
			return false
	return true

func gameOver(deathContext:DracominoUtil.DeathContext = null):
	if isGameOver:
		print("You already died!")
		return
	SoundManager.play("gameover")
	isGameOver = true
	for piece in activePieces:
		lockPiece(piece)
	game_over_earned.emit()
	if deathContext and Archipelago.is_deathlink():
		if Archipelago.conn:
			sendDeathLink(deathContext)
		else:
			hasOfflineDeath = true

func sendDeathLink(deathContext:DracominoUtil.DeathContext):
	if Archipelago.is_deathlink() and Archipelago.conn:
		deathlink_earned.emit(deathContext) # For DracominoHandler to handle

func resetGame():
	# Re-render irregular board
	_generateLineOffsets()
	var focusPiece:Piece = getFocusPiece()
	# Send deathlink message
	if sendDeathOnRestart and not isGameOver and not boardIsFresh:
		SoundManager.play("gameover")
		var deathContext := DracominoUtil.DeathContext.new(
			# category
			"RESTART_NEAR_GAME_OVER" if focusPiece and isInDanger()
			else "RESTART_WITH_PIECES" if focusPiece
			else "RESTART_HELD_PIECE" if _lastHeldPieceContext # TODO: Not possible anymore
			else "RESTART",
			# itemContext
			focusPiece.context if focusPiece
			else _lastHeldPieceContext
		)
		if not deathContext.itemContext and pieceTimer.isAFK():
			deathContext.addContext("WAITED")
			deathContext.formatValues.merge({waittime = pieceTimer.toPrettyTime()})
		sendDeathLink(deathContext)
	
	# Clean up tile space objects	
	for space:TileSpace in tileSpaces.values():
		space.reset()

	# Destroy temporary tile spaces
	for space:TileSpace in temp_tileSpaces.values():
		space.destroy()
	temp_tileSpaces.clear()

	# Clean up temporary objects
	for ctx:BoardObjectContext in temp_boardObjectLookup.values():
		ctx.destroy()
	temp_boardObjectLookup.clear()

	# Clear effects and queue
	effectHandler.on_board_reset()

	# Delete current pieces
	for piece in activePieces:
		deletePiece(piece)
	for piece in entities:
		deletePiece(piece)
	activePieces_changed.emit()
	activePieces.clear() # Clear now to avoid weird race condition
	entities.clear()

	# Clear previews and hold
	if previewStorage: previewStorage.clear()
	if holdStorage: holdStorage.clear()

	# Reset variables
	isGameOver = false
	boardIsFresh = true
	linesCleared = 0
	clearingChunks.clear()
	resetFlagHolder()

	# Clear board
	activatedTileHandler.clear()
	clear()
	game_started.emit()

	# Create new piece
	requestPiece.call_deferred()

func collectBoardObject(state:DracominoHandler.StateBoardObject): ## Signals a board object's state to be collected and unregisters it
	unregisterBoardObject(state)
	item_pickedup.emit(state)

func lockPiece(piece:Piece):
	if piece.is_queued_for_deletion() or piece.placed:
		return
	for cell in piece.globalCells:
		if (
			cell.y >= BOUNDS.position.y
			and cell.y < BOUNDS.end.y
			and cell.x >= rowOffsets.get(cell.y, BOUNDS.position.x)
			and cell.x < rowEnds.get(cell.y, BOUNDS.end.x)
		):
			var mapCoord:Vector2i = cell
			# Lock cells if not entity
			if not piece.isEntity: set_cell(mapCoord, 0, Vector2i(piece.colorId, SET_TILE_ATLAS_ROW))
			# Pick up coins touched
			var space:TileSpace = getTileSpaceAtMapCoord(mapCoord)
			if space:
				for ctx:BoardObjectContext in space.allObjects:
					var state:DracominoHandler.StateBoardObject = ctx.state
					var bo:BoardObject = ctx.getBoardObject()
					if bo:
						bo.reactToCover(piece)
					else:
						# Board objects that are just regular nodes get collected
						collectBoardObject(state)

	# Allow board to send death on restart
	boardIsFresh = false

	var onLockEffect:DracominoHandler.StateItem = piece.attachedEffects.get("on_lock")
	if not isGameOver:
		# If this was a trap, mark it as used
		piece.markEffectsAsUsed()
		# Check which rows are fill and prepare to clear them
		var fullRows:Array[int] = getFullRows()
		if fullRows.size() > 0:
			if onLockEffect: effectHandler.bufferEffect(onLockEffect)
			linesCleared += fullRows.size()

			# Get rows bordering the full ones
			var borderingRows:Array[int]
			for row:int in fullRows:
				if not borderingRows.has(row + 1):
					borderingRows.append(row + 1)
				if not borderingRows.has(row - 1):
					borderingRows.append(row - 1)
			
			# Get entities occupying bordering rows
			var crystallizedEnts:Array[Piece] = []
			var uncrystallizedEnts:Array[Piece] = entities.duplicate()
			for row:int in borderingRows:
				for ent:Piece in uncrystallizedEnts.duplicate():
					for cell:Vector2i in ent.globalCells:
						if cell.y == row:
							crystallizedEnts.append(ent)
							uncrystallizedEnts.erase(ent)
							break
			
			# Create clearing chunks
			for row:int in fullRows:	
				var chunk := ClearingChunk.new(row, rowOffsets.get(row, BOUNDS.position.x))
				clearingChunks.append(chunk)
				processClearingChunk(chunk)

			# Crystallize on entities
			for ent:Piece in crystallizedEnts:
				(clearingChunks.back() as ClearingChunk).completed.connect(ent.getCrystallizedOn.bind(fullRows.size()))
		else:
			if onLockEffect: effectHandler.tryToTriggerEffect(onLockEffect)
	
	# Convert to active pieces to entity when applickable, otherwise delete
	if piece.isEntity:
		piece.placed = true
		activePieces.erase(piece)
		if not entities.has(piece):
			entities.append(piece)
	else:
		deletePiece(piece)
	
	# Check if requesting next piece is blocked (because you'll get another as a result of a minigame)
	var fx = effectHandler.getEffectObject(onLockEffect)
	if fx and fx.blockRequestPiece and not isGameOver:
		pass
	else:
		activePieces_changed.emit()

	SignalBus.getSignal("effect_duration_down").emit() # Used to count down effect duration

func checkPieceTouchedTiles(piece:Piece) -> void: ## React to any tile spaces with objects that react to being touched
	var getLocked:bool = false
	for cell in piece.globalCells:
		if (
			cell.y >= BOUNDS.position.y
			and cell.y < BOUNDS.end.y
			and cell.x >= rowOffsets.get(cell.y, BOUNDS.position.x)
			and cell.x < rowEnds.get(cell.y, BOUNDS.end.x)
		):
			var mapCoord:Vector2i = cell
			# Touch board objects
			var space:TileSpace = getTileSpaceAtMapCoord(mapCoord)
			if space:
				for ctx:BoardObjectContext in space.allObjects:
					var bo:BoardObject = ctx.getBoardObject()
					if bo:
						bo.reactToTouch(piece)
						if bo.lockPieceOnTouch:
							getLocked = true
	if getLocked:
		lockPiece(piece)

func getFullRows() -> Array[int]:
	var fullRows:Array[int] = []
	for y in range(BOUNDS.position.y, BOUNDS.end.y):
		# Ignore chunks that are already recognized as clearing
		if isRowClearing(y):
			continue
		# Check if row is full
		var full:bool = true
		for x in range(rowOffsets.get(y, BOUNDS.position.x), rowEnds.get(y, BOUNDS.end.x)):
			if not isTileFilled(Vector2i(x, y)):
				full = false
				break
		if full:
			fullRows.append(y)
	if fullRows.size():
		# Figure out if this is a check or not so we can play the correct sound
		var isMissingLineCheck:bool = false
		for i in fullRows:
			var row:int = BOUNDS.end.y - i - 1
			if _linemappings.has(getAdjustedRow(row)):
				var line:int = _linemappings.get(getAdjustedRow(row), 0) 
				isMissingLineCheck = _missinglines.get(line, false)
		SoundManager.play("lineclear_check" if isMissingLineCheck else "lineclear")
	return fullRows

func isRowClearing(row:int) -> bool:
	for chunk in clearingChunks:
		if chunk.row == row:
			return true
	return false

func isPieceOnTopRow(piece:Piece) -> bool:
	for cell in piece.globalCells:
		if cell.y <= BOUNDS.position.y:
			return true
	return false

func isPieceBottomOnRow(piece:Piece, row:int) -> bool:
	if not piece or not piece.globalCells.size(): return false
	var lowestY = BOUNDS.position.y
	for cell:Vector2i in piece.globalCells:
		if cell.y > lowestY:
			lowestY = cell.y
	return row == lowestY

func isInDanger() -> bool:
	for y in range(DANGER_ZONE.position.y, DANGER_ZONE.end.y):
		for x in range(DANGER_ZONE.position.x, DANGER_ZONE.end.x):
			if isTileOccupied(Vector2i(x,y)):
				return true
	return false

func pushRows(clearedChunk:ClearingChunk) -> void:
	if upsidedownRows:
		pushRowsUp(clearedChunk)
	else:
		pushRowsDown(clearedChunk)

func pushRowsDown(clearedChunk:ClearingChunk) -> void:
	# Move tiles down
	for y in range(clearedChunk.row, BOUNDS.position.y -1, -1):
		for x in range(
			# Move the entire width of both affected rows combined
			min(rowOffsets.get(y, BOUNDS.position.x), rowOffsets.get(y - 1, BOUNDS.position.x)),
			max(rowEnds.get(y, BOUNDS.end.x), rowEnds.get(y - 1, BOUNDS.end.x))
		):
			set_cell(Vector2i(x,y), 0, get_cell_atlas_coords(Vector2i(x, y - 1)))
		# Move entities down
		for ent:Piece in entities:
			if isPieceBottomOnRow(ent,y-1):
				ent.move(Vector2i.DOWN)

	activatedTileHandler.pushRowsDown(clearedChunk.row)
			
	# Move clearing chunks down
	for chunk in clearingChunks:
		if chunk.row < clearedChunk.row:
			chunk.pushDownOrUp(1)

	# Update ghosts
	updateAllGhosts()

func pushRowsUp(clearedChunk:ClearingChunk) -> void:
	# Move tiles down
	for y in range(clearedChunk.row, BOUNDS.end.y):
		for x in range(
			# Move the entire width of both affected rows combined
			min(rowOffsets.get(y, BOUNDS.position.x), rowOffsets.get(y + 1, BOUNDS.position.x)),
			max(rowEnds.get(y, BOUNDS.end.x), rowEnds.get(y + 1, BOUNDS.end.x))
		):
			set_cell(Vector2i(x,y), 0, get_cell_atlas_coords(Vector2i(x, y + 1)))
		# Move entities down
		for ent:Piece in entities:
			if isPieceBottomOnRow(ent,y+1):
				ent.move(Vector2i.UP)

	activatedTileHandler.pushRowsUp(clearedChunk.row)
			
	# Move clearing chunks up
	for chunk in clearingChunks:
		if chunk.row > clearedChunk.row:
			chunk.pushDownOrUp(-1)

	# Update ghosts
	updateAllGhosts()

func areCellsOpen(cells:Array[Vector2i], invalidCells:Array[Vector2i] = [], clearingRowsAreOpen:bool = false) -> bool:
	for cell in cells:
		if clearingRowsAreOpen and isRowClearing(cell.y):
			continue
		var clampedRow:int = max(cell.y, BOUNDS.position.y) # Treat rows above as highest visible
		if (
			isTileOccupied(cell)
			or cell.x < rowOffsets.get(clampedRow, BOUNDS.position.x) or cell.x >= rowEnds.get(clampedRow, BOUNDS.end.x) # Check horizontal bounds
			or cell.y >= BOUNDS.end.y # Check if reached bottom
			or invalidCells.has(cell)
		):
			return false
	return true

func getCollidingPiece(cells:Array[Vector2i], sourcePiece:Piece) -> Piece:
	for piece:Piece in activePieces:
		if piece != sourcePiece and piece.collidible:
			for cell:Vector2i in cells:
				if piece.globalCells.has(cell):
					return piece
	return null

func getAllCollidingPieces(cells:Array[Vector2i], sourcePiece:Piece) -> Array[Piece]:
	var ret:Array[Piece] = []
	for piece:Piece in activePieces:
		if piece != sourcePiece and piece.collidible:
			for cell:Vector2i in cells:
				if piece.globalCells.has(cell):
					ret.append(piece)
					break
	return ret

func cellsHaveStickyObject(cells:Array[Vector2i]) -> bool: ## Return true if a BoardObject with lockPieceOnTouch occupies the cell
	for cell:Vector2i in cells:
		var space:TileSpace = getTileSpaceAtMapCoord(cell)
		if space and space.willLockPieceOnTouch():
			return true
	return false		

func updateAllGhosts():
	var floatingPieces:Array[Piece] = []
	var invalidCells:Array[Vector2i] = []
	var relativePositions:Dictionary[Piece, Vector2i]
	for piece in activePieces:
		if piece.ghost:
			floatingPieces.append(piece)
			relativePositions[piece] = Vector2i.ZERO

	while floatingPieces.size():
		var somethingLanded:bool = false
		for piece:Piece in floatingPieces.duplicate():
			if (
				cellsHaveStickyObject(getTranslatedCells(piece.globalCells, relativePositions[piece])) 
				or not areCellsOpen(getTranslatedCells(piece.globalCells, relativePositions[piece] + piece.fallDirection), invalidCells, false)
			):
				piece.ghost.relativePosition = relativePositions[piece]
				floatingPieces.erase(piece)
				mergeCells(invalidCells, getTranslatedCells(piece.globalCells, piece.ghost.relativePosition))
				somethingLanded = true
		if not somethingLanded:
			for piece:Piece in floatingPieces:
				relativePositions[piece] += piece.fallDirection

# Tile space helpers
func getTileSpace(coordinates:Vector2i) -> TileSpace: ## Get a real tile space
	return tileSpaces.get(coordinates, null)

func getTempTileSpace(coordinates:Vector2i) -> TileSpace: ## Get a temporary tile space
	return temp_tileSpaces.get(coordinates, null)

func makeOrGetTileSpace(coordinates:Vector2i) -> TileSpace: ## Make a real tile space
	var space:TileSpace = tileSpaces.get(coordinates, null)
	if space is not TileSpace:
		space = TileSpace.new(coordinates)
		tileSpaces[coordinates] = space
	return space

func makeOrGetTempTileSpace(coordinates:Vector2i) -> TileSpace: ## Make a temporary tile space
	var space:TileSpace = temp_tileSpaces.get(coordinates, null)
	if space is not TileSpace:
		space = TileSpace.new(coordinates)
		temp_tileSpaces[coordinates] = space
	return space

func getTileSpaceAtMapCoord(mapCoordinates:Vector2i) -> TileSpace: ## Get the correlating tile space (real or temporary) at the board's native coordinates
	var tileSpaceCoordinates:Vector2i = mapToTileSpaceCoordinates(mapCoordinates)
	if isMappedCoordinates(mapCoordinates):
		return getTileSpace(tileSpaceCoordinates)
	return getTempTileSpace(tileSpaceCoordinates)

func makeOrGetTileSpaceAtMapCoord(mapCoordinates:Vector2i) -> TileSpace: ## Make the correlating tile space (real or temporary) at the board's native coordinates
	var tileSpaceCoordinates:Vector2i = mapToTileSpaceCoordinates(mapCoordinates)
	if isMappedCoordinates(mapCoordinates):
		return makeOrGetTileSpace(tileSpaceCoordinates)
	return makeOrGetTempTileSpace(tileSpaceCoordinates)

func isMappedCoordinates(mapCoordinates:Vector2i) -> bool:
	var _row:int = BOUNDS.end.y - mapCoordinates.y - 1 # Get row counting from the bottom
	return _linemappings.has(_row)

func registerBoardObjectIfNotAlready(state:DracominoHandler.StateBoardObject) -> void: ## Adds board object to lookups if not there already
	if state.index >= 0:
		if not boardObjectLookup.has(state.index):
			var space:TileSpace = makeOrGetTileSpace(state.coordinates)
			var ctx:BoardObjectContext = BoardObjectContext.new(state)
			space.addObject(ctx)
			boardObjectLookup[state.index] = ctx
	else:
		if not temp_boardObjectLookup.has(state):
			var space:TileSpace = (
				makeOrGetTileSpace(state.coordinates) if _currentLineSet.get(state.coordinates.y, false)
				else makeOrGetTempTileSpace(state.coordinates)
			)
			var ctx:BoardObjectContext = BoardObjectContext.new(state)
			space.addObject(ctx)
			temp_boardObjectLookup[state] = ctx

func unregisterBoardObject(state:DracominoHandler.StateBoardObject) -> void: ## Removes board object from lookups if there
	assert(state != null, "State should not be null here")
	if state == null: return
	if state.index >= 0:
		var ctx:BoardObjectContext = boardObjectLookup.get(state.index)
		if ctx is BoardObjectContext:
			ctx.destroy()
		boardObjectLookup.erase(state.index)
	else:
		var ctx:BoardObjectContext = temp_boardObjectLookup.get(state)
		if ctx is BoardObjectContext:
			ctx.destroy()
		temp_boardObjectLookup.erase(state)

func mapToTileSpaceCoordinates(mapCoordinates:Vector2i) -> Vector2i:
	var _row:int = BOUNDS.end.y - mapCoordinates.y - 1 # Get row counting from the bottom
	var line:int = lineMappings_local.get(getAdjustedRow(_row), 0) # Get line this row is mapped to
	var tileSpaceCoordinates:Vector2i = Vector2i(mapCoordinates.x - BOUNDS.position.x, line)
	tileSpaceCoordinates.x -= _lineoffsets.get(line, 0) # Adjust from offset
	return tileSpaceCoordinates

#==== Events =====
func _input(event: InputEvent) -> void:
	if event.is_action_type():
		inputTimer.reset()
	
	# Reset pressed state without handling event
	if event is InputEventMouseButton:
		inputTimer.reset()
		if not event.pressed and touchState.isPressed() and event.button_index == MOUSE_BUTTON_LEFT:
			touchState.release_mouse()
			if Config.getSetting("mouseControls", false):
				var focusPiece:Piece = getFocusPiece()
				if focusPiece:
					if touchState.getDragVelocity().y > TOUCH_DRAG_HARD_DROP_SPEED / max(0.1, Config.getSetting("hardDropDragSensitivity", 1.0)):
						_on_hardDrop_input(focusPiece)

func _unhandled_input(event: InputEvent) -> void:
	var focusPiece:Piece = getFocusPiece()
	if not isGameOver:
		if Config.getSetting("debug", false) and event.is_action_pressed("spawn"):
			requestPiece(true)
			get_viewport().set_input_as_handled()
			return
		elif event.is_action_pressed("hold"):
			if FlagManager.isFlagSet("hold_slot"):
				hold()
				get_viewport().set_input_as_handled()
				return
		elif not focusPiece:
			if event.is_action_pressed("ui_accept"):
				requestPiece.call_deferred()
				get_viewport().set_input_as_handled()
				return
		
		# Cycle hold slots
		if holdStorage and holdStorage.storageSlots > 1 and (event.is_action("scrollUp") or event.is_action("scrollDown")):
			var strength:float = Input.get_action_strength("scrollDown") - Input.get_action_strength("scrollUp")
			if strength == 0:
				holdSlotCycleTimer.stop()
				if holdSlotCycleTimer.timeout.is_connected(_on_holdSlotCycleTimer_timeout):
					holdSlotCycleTimer.timeout.disconnect(_on_holdSlotCycleTimer_timeout)
			elif holdSlotCycleTimer.is_stopped():
				var fn:Callable = holdStorage.cycleUp if strength < 0 else holdStorage.cycleDown
				fn.call()
				holdSlotCycleTimer.start()
				if not holdSlotCycleTimer.timeout.is_connected(_on_holdSlotCycleTimer_timeout):
					holdSlotCycleTimer.timeout.connect(_on_holdSlotCycleTimer_timeout.bind(fn))
			get_viewport().set_input_as_handled()
			return
	# Mouse press
	if event is InputEventMouseButton:
		if event.pressed and Config.getSetting("mouseControls", false):
			requestPiece.call_deferred()
			match event.button_index:
				MOUSE_BUTTON_LEFT:
					touchState.press_mouse()
		return
	elif event is InputEventMouseMotion:
		touchState.accumulateDrag(event.screen_relative)

	if focusPiece == null: return
	# Stuff that requires an active piece
	if event.is_action_pressed("hardDrop") and Input.is_action_just_pressed("hardDrop"): # Double check to ignore events from slight axis movement
		_on_hardDrop_input(focusPiece)
	else:
		return
	
	get_viewport().set_input_as_handled()

func _on_hardDrop_input(focusPiece:Piece) -> bool: ## Return true when input should be handled
	if focusPiece.momentumPhysics:
		focusPiece.gravityDrop()
	else:
		if FlagManager.isFlagSet("hard_drop"):
			focusPiece.hardDrop()
		elif (
			ALLOW_GRAVITY_DROP
			and FlagManager.isFlagSet("gravity")
			and activePieces.size() < MAX_PIECES
			# Only gravity drop if it's not your last piece
			and (countNonlockedPieces() > 1 or (previewStorage and previewStorage.getNumStored()))
		):
			focusPiece.gravityDrop()
	return true

func _on_holdSlotCycleTimer_timeout(callback:Callable):
	callback.call()

func _on_Piece_movement_requested(piece:Piece, direction:Vector2i, movementType:int):
	tryMovePiece(piece, direction, movementType)

func _on_Piece_new_cells_requested(piece:Piece, cells:Array[Vector2i]):
	var dirs:Array[Vector2i] = [Vector2i.ZERO]
	var hasKick:bool = FlagManager.isFlagSet("kick")
	if hasKick:
		# Add more directions to push when kick is active
		dirs.append_array([
			Vector2i.DOWN,
			Vector2i.LEFT,
			Vector2i.RIGHT,
			Vector2i.DOWN+Vector2i.LEFT,
			Vector2i.DOWN+Vector2i.RIGHT,
			(Vector2i.DOWN*2)+Vector2i.RIGHT,
			(Vector2i.DOWN*2)+Vector2i.LEFT,
			Vector2i.UP,
		])
		
	for dir:Vector2i in dirs:
		var translatedCells := getTranslatedCells(cells, piece.currentPosition + dir)
		if areCellsOpen(translatedCells) and not getCollidingPiece(translatedCells, piece):
			piece.setCells(cells)
			# Let entities get kicked
			if hasKick:
				for ent:Piece in getOccupyingEntities(piece.globalCells):
					ent.getKickedBy(piece, -dir)
			# Push piece in direction of kick
			piece.move(dir, true)
			SoundManager.play("rotate")
			if dir.x != 0:
				SoundManager.play("move")
			elif dir.y != 0:
				SoundManager.play("move_down")
			return
	SoundManager.play("rotate_fail")

func _on_Piece_moved(piece:Piece):
	checkPieceTouchedTiles(piece)

func _on_Piece_ghost_cells_requested(_piece:Piece, _ghost:GhostPiece):
	updateAllGhosts()

func _on_Piece_focus_lost(piece:Piece):
	if piece.isHardDropped and is_instance_valid(piece) and isPieceOnTopRow(piece):
		_waitingForPieceToGetOutOfTopRow = piece
	else:
		chooseNewFocusPiece(
			piece.isSlowDropped
			or not effectHandler.willBlockRequestPiece(null if not is_instance_valid(piece) else piece.attachedEffects.get("on_lock"))
		)

func _on_Piece_tree_exiting(piece:Piece): # Fallback if piece didn't delete properly
	activePieces.erase(piece)
	entities.erase(piece)

func _on_connected(conn:ConnectionInfo, json:Dictionary):
	conn.deathlink.connect(_on_deathlink)
	if hasOfflineDeath:
		hasOfflineDeath = false
		sendDeathLink(DracominoUtil.DeathContext.new("OFFLINE"))

func _on_deathlink(_source, _cause, _json):
	if not FlagManager.isFlagSet("versus_mode"):
		gameOver()

func _on_newPieceObtained():
	fillPreview()
	requestPiece()

static func flipRow(_row:int) -> int: ## Flips row as if flipping the board upside down
	return Board.BOUNDS.size.y - _row - 1

func getAdjustedRow(_row:int) -> int: ## Flips row as if flipping the board upside down
	if upsidedownRows:
		return flipRow(_row)
	return _row

func _on_DracominoHandler_slot_context_hash_updated(_slotContextHash:int) -> void:
	# New seed loaded so do a full cleanup
	for space:TileSpace in tileSpaces.values():
		space.destroy()
	tileSpaces.clear()
	for space:TileSpace in temp_tileSpaces.values():
		space.destroy()
	temp_tileSpaces.clear()
	boardObjectLookup.clear()
	temp_boardObjectLookup.clear()
	# Reseed random
	_lineoffset_random.seed = _slotContextHash
	_lineoffset_randomSaveState = _lineoffset_random.state
	# New line offsets
	_generateLineOffsets()

func _on_DracominoState_line_mappings_updated(lineMappings:Dictionary = _linemappings) -> void:
	_linemappings = lineMappings
	lineMappings_local = lineMappings.duplicate()
	_currentLineSet.clear()

	# Extend local linemappings
	for i:int in range(lineNumberLabels.size()):
		if not lineMappings_local.has(i) and lineMappings_local.has(i-1):
			lineMappings_local[i] = lineMappings_local.get(i-1, 0) + 1

	# Clear background
	if _is_irregular_board:
		backgroundTileMap.clear()

	for i:int in range(lineNumberLabels.size()):
		var renderLine:bool = false
		if lineMappings.has(i):
			renderLine = true
			_currentLineSet[lineMappings[i]] = true
		# Re-number the labels
		var line:int = lineMappings_local.get(getAdjustedRow(i), 0)
		var _offset:int = _lineoffsets.get(line, 0)
		lineNumberLabels[i].text = str(line + 1) if renderLine else ""
		lineNumberLabels[i].modulate = Color.WHITE if _missinglines.get(line, false) else Color8(0x55,0x55,0x55) # Make dark if collected
		var _p:Node2D = lineNumberLabels[i].get_parent()
		if _p is Node2D:
			if _is_irregular_board:
				_p.position = map_to_local(Vector2i(_offset + BOUNDS.position.x + 1, BOUNDS.end.y-i)) # TODO: + 1 is temporary
			else:
				_p.position = map_to_local(Vector2i(BOUNDS.position.x, BOUNDS.end.y-i)) # TODO: + 1 is temporary
		# Set offsets
		var _row:int = BOUNDS.end.y - i - 1
		rowOffsets[_row] = _offset
		rowEnds[_row] = _offset + BOUNDS.size.x
		# Organize the pickups
		for j:int in range(BOUNDS.size.x):
			var vec:Vector2i = Vector2i(j,line)
			var mapCoord = Vector2i(j + BOUNDS.position.x + _offset, _row)
			# Draw board
			if _is_irregular_board:
				backgroundTileMap.set_cell(mapCoord, 0, BACKGROUND_TILE_ATLAS_COORD)
			var space:TileSpace = getTileSpace(vec) if renderLine else getTempTileSpace(vec)
			if space:
				for ctx:BoardObjectContext in space.allObjects:
					# Create if it doesn't exist
					if ctx.node == null:
						ctx.node = createBoardObject(ctx.state.objectName)
						if ctx.node == null:
							# Shouldn't reach this point unless someone did something very wrong
							continue
						add_child(ctx.node)
						var bo:BoardObject = ctx.getBoardObject()
						if bo:
							# Set up the board object
							bo.attachTimerAndOffset(syncTimer, line)
							# Connect signal
							if ctx.state:
								bo.attachState(ctx.state)
								bo.collected.connect(collectBoardObject.bind(ctx.state))
					# Move into the proper place
					ctx.node.position = map_to_local(mapCoord)

func _on_DracominoState_missing_lines_updated(lineLocs: Dictionary[int, bool]) -> void:
	_missinglines = lineLocs
	_on_DracominoState_line_mappings_updated()

func _on_DracominoHandler_board_objects_updated(lookup:Dictionary[int, DracominoHandler.StateBoardObject]) -> void:
	# Add anything that doesn't exist
	for index:int in lookup.keys():
		var state:DracominoHandler.StateBoardObject = lookup[index]
		registerBoardObjectIfNotAlready(state)

	# Remove anything that's disappeared
	for index:int in boardObjectLookup.keys():
		if not lookup.has(index):
			unregisterBoardObject(boardObjectLookup[index].state)
	_on_DracominoState_line_mappings_updated()

func _on_activePieces_changed():
	chooseNewFocusPiece(true)

func _on_mode_enabled():
	inputTimer.reset()
	pieceTimer.isAFK()
	requestPiece()

func _on_FishingBoard_piece_selected(piece:Piece) -> void:
	if previewStorage:
		var popped = previewStorage.popPieceByPiece(piece)
		if popped:
			print("Fished up a %s"%piece.prettyName)
			spawnPiece(popped)
			return
	requestPiece()

func _on_effected_activated(item:DracominoHandler.StateItem):
	if FlagManager.isFlagSet("trap_link") and item and item.data and not item.usedTrapLink:
		var trapLinkAlias:String = CONSTANTS.TRAP_ALIASES.get(item.data.internalName, "")
		if trapLinkAlias and Archipelago.conn:
			item.usedTrapLink = true
			Archipelago.conn.send_traplink(trapLinkAlias)
			print("Board: Sending trap: ", trapLinkAlias)

func _on_effect_impatience():
	var tween:Tween = create_tween().set_parallel()
	SoundManager.play("trap")
	for i in range(EFFECT_IMPATIENCE_NUM_PIECES_TO_SPAWN):
		tween.tween_callback(requestPiece.bind(true)).set_delay(i*0.5)

func _on_effect_web():
	SoundManager.play("trap")
	# Get a list of empty spaces
	var validTileSpaceCoords:Array[Vector2i] = []
	for y in range(EFFECT_WEB_BOUNDS.position.y, EFFECT_WEB_BOUNDS.end.y):
		for x in range(rowOffsets.get(y, EFFECT_WEB_BOUNDS.position.x), rowEnds.get(y, EFFECT_WEB_BOUNDS.end.x)):
			var vec:Vector2i = Vector2i(x, y)
			if not isTileFilled(vec):
				var space:TileSpace = getTileSpaceAtMapCoord(vec)
				if not space or not space.hasObjects():
					validTileSpaceCoords.append(mapToTileSpaceCoordinates(vec))

	# Make webs
	for i in range(EFFECT_WEB_NUM_TO_SPAWN):
		if validTileSpaceCoords.is_empty():
			break
		var coords:Vector2i = validTileSpaceCoords.pop_at(randi_range(0, validTileSpaceCoords.size()-1))
		var state:DracominoHandler.StateBoardObject = DracominoHandler.StateBoardObject.new(coords, &"web")
		# Bind to a line in this act
		state.homeLine = coords.y
		var _linemapping_values:Array[int] = _linemappings.values()
		while state.homeLine >= 0 and not _linemapping_values.has(state.homeLine):
			state.homeLine -= 1
		#
		var ctx:BoardObjectContext = BoardObjectContext.new(state)
		registerBoardObjectIfNotAlready(state)

	_on_DracominoState_line_mappings_updated()
	updateAllGhosts()

func _on_boardeffect_queued():
	EffectHandler.tryToTriggerNextBoardEffect(self)

func _on_versusMode_setting_changed():
	if effectHandler: effectHandler.allowTriggeringEffects = not FlagManager.isFlagSet("versus_mode")

func _on_drag_action_activated(action:StringName, isEcho:bool = false):
	var focusPiece:Piece = getFocusPiece()
	if focusPiece == null: return
	match action:
		"hardDrop": _on_hardDrop_input(focusPiece)
