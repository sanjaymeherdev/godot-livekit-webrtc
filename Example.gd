extends Node
## Example.gd — Shows how to use LiveKitRoom in your game

@export var server_url: String = "wss://your-project.livekit.cloud"
@export var token: String = ""   # Generate server-side

var lk: Node

func _ready() -> void:
	# Request mic permission on Android
	if OS.get_name() == "Android":
		OS.request_permission("RECORD_AUDIO")
		await get_tree().create_timer(1.0).timeout

	# Load LiveKitRoom
	lk = load("res://addons/livekit_webrtc/LiveKitRoom.gd").new()
	add_child(lk)

	# Connect signals
	lk.connected.connect(func(): print("✅ Connected! Room:", lk.get_room_name()))
	lk.disconnected.connect(func(r): print("❌ Disconnected:", r))
	lk.reconnecting.connect(func(): print("🔄 Reconnecting..."))
	lk.connection_failed.connect(func(r): push_error("Connection failed: " + r))
	lk.participant_joined.connect(func(id): print("👤 Joined:", id))
	lk.participant_left.connect(func(id): print("👤 Left:", id))
	lk.speaking_changed.connect(func(id, s): print("🎤", id, "speaking:", s))
	lk.data_received.connect(_on_data)

	# Connect
	if token != "":
		lk.connect_to_room(server_url, token)


func join_room() -> void:
	lk.connect_to_room(server_url, token)


func leave_room() -> void:
	lk.disconnect_from_room()


func toggle_mic(on: bool) -> void:
	lk.enable_microphone(on)


func send_message(text: String) -> void:
	lk.publish_data(text.to_utf8_buffer(), true)


func _on_data(sender: String, data: PackedByteArray, _reliable: bool) -> void:
	print("📦 From ", sender, ": ", data.get_string_from_utf8())
