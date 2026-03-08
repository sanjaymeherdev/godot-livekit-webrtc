extends Node
## LiveKitRoom.gd
## Drop-in replacement for the C++ GDExtension version.
## Same API — just add this node to your scene and connect signals.
##
## Setup:
##   1. Add LiveKitRoom.tscn to your scene (or instantiate LiveKitRoom.gd)
##   2. Call connect_to_room(url, token)
##   3. Connect signals

# ── Signals (same API as the C++ version) ─────────────────────────────────────
signal connected
signal disconnected(reason: String)
signal reconnecting
signal connection_failed(reason: String)
signal participant_joined(identity: String)
signal participant_left(identity: String)
signal track_subscribed(identity: String, track_sid: String, kind: String)
signal track_unsubscribed(identity: String, track_sid: String)
signal data_received(sender_identity: String, data: PackedByteArray, reliable: bool)
signal speaking_changed(identity: String, speaking: bool)

# ── Exported properties ────────────────────────────────────────────────────────
@export var auto_subscribe: bool = true
@export var reconnect_attempts: int = 3
@export var audio_output_gain: float = 1.0 :
	set(v):
		audio_output_gain = v
		_update_audio_gain()

# ── Internal ───────────────────────────────────────────────────────────────────
var _signaling: Node = null
var _reconnect_count := 0
var _last_url := ""
var _last_token := ""
var _audio_players := {}   # identity → AudioStreamPlayer

const LiveKitSignaling = preload("res://addons/livekit_webrtc/LiveKitSignaling.gd")

# ── Lifecycle ──────────────────────────────────────────────────────────────────
func _ready() -> void:
	_signaling = LiveKitSignaling.new()
	_signaling.name = "_signaling"
	add_child(_signaling)

	_signaling.connected_to_room.connect(_on_connected)
	_signaling.disconnected_from_room.connect(_on_disconnected)
	_signaling.connection_failed.connect(_on_connection_failed)
	_signaling.participant_joined.connect(_on_participant_joined)
	_signaling.participant_left.connect(_on_participant_left)
	_signaling.data_received.connect(_on_data_received)
	_signaling.speaking_changed.connect(func(id, s): emit_signal("speaking_changed", id, s))

# ── Public API ─────────────────────────────────────────────────────────────────
func connect_to_room(url: String, token: String) -> void:
	_last_url = url
	_last_token = token
	_reconnect_count = 0
	_signaling.join(url, token)


func disconnect_from_room() -> void:
	_signaling.leave()
	_cleanup_audio()


func is_connected_to_room() -> bool:
	return _signaling.is_connected_to_room()


func enable_microphone(enabled: bool) -> void:
	_signaling.enable_microphone(enabled)


func enable_camera(_enabled: bool) -> void:
	push_warning("LiveKitRoom: camera not yet supported in GDScript mode")


func publish_data(data: PackedByteArray, reliable: bool = true) -> void:
	_signaling.send_data(data, reliable)


func get_room_name() -> String:
	return _signaling.get_room_name()


func get_local_participant_identity() -> String:
	return _signaling.get_local_identity()


func get_participant_count() -> int:
	return _signaling._peers.size()


func get_participant_identities() -> Array:
	return _signaling._peers.keys()

# ── Signal forwarding ──────────────────────────────────────────────────────────
func _on_connected(room_name: String, _identity: String) -> void:
	_reconnect_count = 0
	print("[LiveKitRoom] Connected to room: ", room_name)
	emit_signal("connected")


func _on_disconnected(reason: String) -> void:
	if _reconnect_count < reconnect_attempts:
		_reconnect_count += 1
		print("[LiveKitRoom] Reconnecting (attempt ", _reconnect_count, "/", reconnect_attempts, ")")
		emit_signal("reconnecting")
		await get_tree().create_timer(2.0 * _reconnect_count).timeout
		_signaling.join(_last_url, _last_token)
	else:
		emit_signal("disconnected", reason)
		_cleanup_audio()


func _on_connection_failed(reason: String) -> void:
	emit_signal("connection_failed", reason)


func _on_participant_joined(identity: String, _sid: String) -> void:
	emit_signal("participant_joined", identity)


func _on_participant_left(identity: String, _sid: String) -> void:
	_remove_audio_player(identity)
	emit_signal("participant_left", identity)


func _on_data_received(sender: String, data: PackedByteArray, reliable: bool) -> void:
	emit_signal("data_received", sender, data, reliable)

# ── Audio helpers ──────────────────────────────────────────────────────────────
func _update_audio_gain() -> void:
	for identity in _audio_players:
		var player: AudioStreamPlayer = _audio_players[identity]
		player.volume_db = linear_to_db(audio_output_gain)


func _remove_audio_player(identity: String) -> void:
	if _audio_players.has(identity):
		_audio_players[identity].queue_free()
		_audio_players.erase(identity)


func _cleanup_audio() -> void:
	for identity in _audio_players:
		_audio_players[identity].queue_free()
	_audio_players.clear()
