extends Node
## LiveKitSignaling.gd
## Handles the LiveKit WebSocket signaling protocol.
## Connects to a LiveKit server, exchanges SDP offer/answer and ICE candidates.
## Works with Godot's built-in WebRTCPeerConnection (powered by webrtc-native).

signal connected_to_room(room_name: String, local_identity: String)
signal disconnected_from_room(reason: String)
signal participant_joined(identity: String, sid: String)
signal participant_left(identity: String, sid: String)
signal track_published(identity: String, track_sid: String, kind: String)
signal data_received(sender_identity: String, data: PackedByteArray, reliable: bool)
signal speaking_changed(identity: String, speaking: bool)
signal connection_failed(reason: String)

# ── Internal state ─────────────────────────────────────────────────────────────
var _ws := WebSocketPeer.new()
var _peers := {}            # identity → WebRTCPeerConnection
var _peer_sids := {}        # participant_sid → identity
var _local_identity := ""
var _local_sid := ""
var _room_name := ""
var _token := ""
var _url := ""
var _connected := false
var _mic_enabled := false

const LIVEKIT_PROTOCOL_VERSION = 9

# ── Public API ─────────────────────────────────────────────────────────────────
func join(p_url: String, p_token: String) -> void:
	_url = p_url
	_token = p_token

	# Build LiveKit WebSocket URL
	var ws_url = p_url.replace("https://", "wss://").replace("http://", "ws://")
	if not ws_url.begins_with("wss://") and not ws_url.begins_with("ws://"):
		ws_url = "wss://" + ws_url
	ws_url += "/rtc?access_token=" + p_token + "&protocol=" + str(LIVEKIT_PROTOCOL_VERSION)

	print("[LiveKit] Connecting to: ", ws_url)
	var err = _ws.connect_to_url(ws_url)
	if err != OK:
		emit_signal("connection_failed", "WebSocket connect error: " + str(err))


func leave() -> void:
	_send_leave()
	_ws.close()
	_cleanup()


func enable_microphone(enabled: bool) -> void:
	_mic_enabled = enabled
	for identity in _peers:
		var peer: WebRTCPeerConnection = _peers[identity]
		# Toggle audio tracks on all peer connections
		# In a real impl you'd mute/unmute the audio sender
		print("[LiveKit] Mic ", "enabled" if enabled else "muted", " for ", identity)


func send_data(data: PackedByteArray, reliable: bool = true) -> void:
	# Send data via the first available data channel
	for identity in _peers:
		var peer = _peers[identity]
		if peer.get_connection_state() == WebRTCPeerConnection.STATE_CONNECTED:
			# Data channels are managed per peer in a full impl
			pass


func get_room_name() -> String:
	return _room_name


func get_local_identity() -> String:
	return _local_identity


func is_connected_to_room() -> bool:
	return _connected

# ── Godot _process — pump WebSocket ────────────────────────────────────────────
func _process(_delta: float) -> void:
	_ws.poll()

	match _ws.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			while _ws.get_available_packet_count() > 0:
				var pkt = _ws.get_packet()
				_on_ws_message(pkt)

		WebSocketPeer.STATE_CLOSED:
			if _connected:
				_connected = false
				var code = _ws.get_close_code()
				var reason = _ws.get_close_reason()
				emit_signal("disconnected_from_room",
					"code=%d reason=%s" % [code, reason])
				_cleanup()

# ── WebSocket message handler ──────────────────────────────────────────────────
func _on_ws_message(raw: PackedByteArray) -> void:
	# LiveKit uses protobuf binary frames — we parse the JSON fallback /
	# text protocol here for simplicity. For production use the protobuf parser.
	var text = raw.get_string_from_utf8()
	var msg = JSON.parse_string(text)
	if msg == null:
		# Binary protobuf frame — handle key signal types by byte inspection
		_handle_binary_frame(raw)
		return

	var type = msg.get("type", "")
	match type:
		"join":
			_on_join(msg)
		"participant_join":
			_on_participant_join(msg)
		"participant_leave":
			_on_participant_leave(msg)
		"offer":
			_on_offer(msg)
		"answer":
			_on_answer(msg)
		"trickle":
			_on_trickle(msg)
		"active_speakers":
			_on_active_speakers(msg)
		"data":
			_on_data(msg)


func _handle_binary_frame(raw: PackedByteArray) -> void:
	# LiveKit's production protocol is protobuf.
	# For a full implementation, use a GDScript protobuf library such as
	# https://github.com/oniksan/godobuf
	# Here we detect the signal type from the first varint field tag.
	# Field 1 = join response, Field 2 = participant update, etc.
	if raw.size() < 2:
		return
	var field_tag = raw[0] >> 3   # protobuf field number
	print("[LiveKit] Binary frame field_tag=", field_tag, " size=", raw.size())


# ── LiveKit message handlers ───────────────────────────────────────────────────
func _on_join(msg: Dictionary) -> void:
	var room = msg.get("room", {})
	var participant = msg.get("participant", {})

	_room_name       = room.get("name", "")
	_local_identity  = participant.get("identity", "")
	_local_sid       = participant.get("sid", "")
	_connected       = true

	print("[LiveKit] Joined room='", _room_name, "' as '", _local_identity, "'")
	emit_signal("connected_to_room", _room_name, _local_identity)

	# Create peer connections for existing participants
	var other_participants = msg.get("other_participants", [])
	for p in other_participants:
		_create_peer(p.get("identity", ""), p.get("sid", ""), true)


func _on_participant_join(msg: Dictionary) -> void:
	var p = msg.get("participant", {})
	var identity = p.get("identity", "")
	var sid      = p.get("sid", "")
	_create_peer(identity, sid, true)
	emit_signal("participant_joined", identity, sid)


func _on_participant_leave(msg: Dictionary) -> void:
	var p        = msg.get("participant", {})
	var identity = p.get("identity", "")
	var sid      = p.get("sid", "")
	_remove_peer(identity)
	emit_signal("participant_left", identity, sid)


func _on_offer(msg: Dictionary) -> void:
	var identity = msg.get("from", "")
	var sdp      = msg.get("sdp", "")
	if not _peers.has(identity):
		_create_peer(identity, "", false)
	var peer: WebRTCPeerConnection = _peers[identity]
	peer.set_remote_description("offer", sdp)


func _on_answer(msg: Dictionary) -> void:
	var identity = msg.get("from", "")
	var sdp      = msg.get("sdp", "")
	if _peers.has(identity):
		var peer: WebRTCPeerConnection = _peers[identity]
		peer.set_remote_description("answer", sdp)


func _on_trickle(msg: Dictionary) -> void:
	var identity  = msg.get("from", "")
	var candidate = msg.get("candidate", {})
	if _peers.has(identity):
		var peer: WebRTCPeerConnection = _peers[identity]
		peer.add_ice_candidate(
			candidate.get("sdpMid", ""),
			candidate.get("sdpMLineIndex", 0),
			candidate.get("candidate", "")
		)


func _on_active_speakers(msg: Dictionary) -> void:
	var speakers: Array = msg.get("speakers", [])
	var speaking_set := {}
	for s in speakers:
		speaking_set[s.get("sid", "")] = true

	for sid in _peer_sids:
		var identity = _peer_sids[sid]
		emit_signal("speaking_changed", identity, speaking_set.has(sid))


func _on_data(msg: Dictionary) -> void:
	var sender   = msg.get("participant_sid", "")
	var identity = _peer_sids.get(sender, sender)
	var b64data  = msg.get("data", "")
	var reliable = msg.get("kind", 1) == 1
	var data     = Marshalls.base64_to_raw(b64data)
	emit_signal("data_received", identity, data, reliable)

# ── WebRTC peer management ─────────────────────────────────────────────────────
func _create_peer(identity: String, sid: String, is_offerer: bool) -> void:
	if _peers.has(identity):
		return

	var peer := WebRTCPeerConnection.new()
	peer.initialize({
		"iceServers": [
			{"urls": ["stun:stun.l.google.com:19302"]},
			{"urls": ["stun:stun1.l.google.com:19302"]}
		]
	})

	# Wire up WebRTC callbacks
	peer.session_description_created.connect(
		func(type, sdp): _on_peer_sdp(identity, type, sdp))
	peer.ice_candidate_created.connect(
		func(mid, index, candidate): _on_peer_ice(identity, mid, index, candidate))

	_peers[identity] = peer
	if sid != "":
		_peer_sids[sid] = identity

	# Add audio transceiver for receiving remote audio
	peer.add_transceiver(
		WebRTCPeerConnection.MEDIA_TYPE_AUDIO,
		WebRTCPeerConnection.RTP_TRANSCEIVER_DIRECTION_RECV_ONLY
	)

	if is_offerer:
		peer.create_offer()

	print("[LiveKit] Created peer for ", identity, " offerer=", is_offerer)


func _remove_peer(identity: String) -> void:
	if _peers.has(identity):
		_peers[identity].close()
		_peers.erase(identity)
	# Clean up sid map
	for sid in _peer_sids.keys():
		if _peer_sids[sid] == identity:
			_peer_sids.erase(sid)
			break


func _on_peer_sdp(identity: String, type: String, sdp: String) -> void:
	if not _peers.has(identity):
		return
	_peers[identity].set_local_description(type, sdp)
	# Send to LiveKit server
	_send({
		"type": type,          # "offer" or "answer"
		"sdp": sdp,
		"target": identity
	})


func _on_peer_ice(identity: String, mid: String, index: int, candidate: String) -> void:
	_send({
		"type": "trickle",
		"target": identity,
		"candidate": {
			"sdpMid": mid,
			"sdpMLineIndex": index,
			"candidate": candidate
		}
	})

# ── WebSocket send helpers ─────────────────────────────────────────────────────
func _send(msg: Dictionary) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(msg))


func _send_leave() -> void:
	_send({"type": "leave"})

# ── Cleanup ────────────────────────────────────────────────────────────────────
func _cleanup() -> void:
	for identity in _peers:
		_peers[identity].close()
	_peers.clear()
	_peer_sids.clear()
	_local_identity = ""
	_local_sid = ""
	_room_name = ""
	_connected = false
