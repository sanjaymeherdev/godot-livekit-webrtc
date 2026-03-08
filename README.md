# Godot 4 LiveKit WebRTC

LiveKit real-time audio/video for Godot 4 — pure GDScript signaling layer
on top of the official [webrtc-native](https://github.com/godotengine/webrtc-native) plugin.

**No C++ compilation. No Rust. No NDK headaches.**
Works on Android, Linux, Windows, macOS, iOS.

## How it works

```
Your GDScript
    └── LiveKitRoom.gd          ← same API as the C++ version
          └── LiveKitSignaling.gd  ← WebSocket → LiveKit server
                └── WebRTCPeerConnection  ← Godot built-in (powered by webrtc-native)
```

## Installation

1. Download the latest zip from [Releases](../../releases)
2. Extract into your Godot project root
3. Enable plugins in **Project → Project Settings → Plugins**

## Quick Start

```gdscript
var lk = load("res://addons/livekit_webrtc/LiveKitRoom.gd").new()
add_child(lk)

lk.connected.connect(func(): print("Connected to", lk.get_room_name()))
lk.participant_joined.connect(func(id): print(id, "joined"))
lk.data_received.connect(func(sender, data, _r): print(sender, data.get_string_from_utf8()))

lk.connect_to_room("wss://your-project.livekit.cloud", "YOUR_TOKEN")
```

## API

Same as the C++ GDExtension version:

| Method | Description |
|---|---|
| `connect_to_room(url, token)` | Join a LiveKit room |
| `disconnect_from_room()` | Leave the room |
| `enable_microphone(bool)` | Publish/mute mic |
| `publish_data(bytes, reliable)` | Send data to all peers |
| `get_room_name()` | Current room name |
| `get_local_participant_identity()` | Your identity |
| `get_participant_count()` | Remote participant count |

### Signals
`connected` · `disconnected` · `reconnecting` · `connection_failed`
`participant_joined` · `participant_left`
`track_subscribed` · `track_unsubscribed`
`data_received` · `speaking_changed`

## Android

Add to your export AndroidManifest:
```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
```

Request at runtime:
```gdscript
if OS.get_name() == "Android":
    OS.request_permission("RECORD_AUDIO")
```
