class_name BoardObject extends Node2D

@export var animSync:AnimationSyncConfig

@export var collectOnCover:bool = true
@export var collectOnTouch:bool = false
@export var collectOnCollision:bool = false
@export var lockPieceOnTouch:bool = false
@export var collectSound:StringName = &"itempickup"
@export var deathParticlesScene:PackedScene

var objectName:StringName
var mask:Control

var state:DracominoHandler.StateBoardObject:
	set(value):
		if state == value:
			return
		if state:
			var loc_ctx:DracominoHandler.LocationContext = state.getLocationContext()
			if loc_ctx:
				if loc_ctx.updated.is_connected(locationContext_updated.emit):
					loc_ctx.updated.disconnect(locationContext_updated.emit)
		state = value
		if state:
			var loc_ctx:DracominoHandler.LocationContext = state.getLocationContext()
			if loc_ctx:
				if not loc_ctx.updated.is_connected(locationContext_updated.emit):
					loc_ctx.updated.connect(locationContext_updated.emit.bind(loc_ctx))
				if loc_ctx.item: locationContext_updated.emit(loc_ctx)
			updateMaskTooltip()

static var BOARD_OBJECT_MASK_SCENE:PackedScene = load("res://ui/boardobjectmask.tscn")

signal collected()
signal locationContext_updated(loc_ctx:DracominoHandler.LocationContext)

func _ready() -> void:
	locationContext_updated.connect(updateMaskTooltip.unbind(1))
	var node:Node = BOARD_OBJECT_MASK_SCENE.instantiate()
	if node is Control:
		mask = node
		add_child(mask)
		updateMaskTooltip()
	else:
		node.queue_free()
		printerr("BoardObject._ready error: board object mask is not a control")

func updateMaskTooltip() -> void:
	if mask:
		if state and state.isLocation:
			var locData:CONSTANTS.LocationData = CONSTANTS.LOCATIONS.get(state.loc_id)
			if locData is CONSTANTS.LocationData:
				mask.tooltip_text = locData.prettyName
				var loc_ctx:DracominoHandler.LocationContext = DracominoHandler.LocationContext.getFromId(state.loc_id)
				if loc_ctx and loc_ctx.hinted and loc_ctx.item:
					mask.tooltip_text += "\n(%s)"%loc_ctx.item.getInfoString()
				return
	mask.tooltip_text = ""

func attachTimerAndOffset(timer:ActivityTimer, offset:float) -> void: ## Pass anim sync setup to AnimationSyncConfig
	if animSync:
		animSync.attachTimerAndOffset(timer, offset)

func attachState(_state:DracominoHandler.StateBoardObject) -> void:
	state = _state

func collect() -> void: ## Play sound as if this is collected
	if collectSound:
		SoundManager.play(collectSound)
	makeDeathParticles()
	collected.emit()

func reactToCover(_piece:Piece) -> void: ## Reaction to a piece locking on it
	if collectOnCover:
		collect()

func reactToTouch(_piece:Piece) -> void: ## Reaction to a piece touching it
	if objectName:
		SignalBus.getSignal("boardObject_%s_touched"%objectName).emit()
	if collectOnTouch:
		collect()

func makeDeathParticles() -> void:
	if deathParticlesScene:
		var particles:Node = deathParticlesScene.instantiate()
		add_sibling(particles)

		if particles is Node2D:
			(particles as Node2D).global_position = global_position
			
		if particles is CPUParticles2D:
			particles.finished.connect(particles.queue_free)
			particles.one_shot = true
			particles.emitting = true

func _on_BoardObjectCollisionArea_area_entered(area:Area2D) -> void:
	if collectOnCollision:
		collect()
