extends Node
## Autoload "Net": connection lifecycle, player registry + spawning,
## ping bookkeeping, and last-action RTT.
##
## Architecture: the host (peer 1) is authoritative for all dungeon state and
## the player registry. Clients own only their own capsule's movement.

signal game_started
signal players_changed
signal rtt_measured(ms: int)
signal net_error(msg: String)
signal session_ended(msg: String)

const DEFAULT_PORT := 24565
const MAX_PLAYERS := 4

var my_name := "Player"
var active := false
var autotest := false
var player_names := {}   # peer_id -> String
var player_pings := {}   # peer_id -> int (ms)
var player_spawns := {}  # peer_id -> Vector3
var last_rtt := -1       # ms, -1 = no panel action yet

var _spawn_count := 0
var _ping_timer: Timer

var _spawn_points := [
	Vector3(-7.5, 0.2, -7.5), Vector3(7.5, 0.2, -7.5),
	Vector3(-7.5, 0.2, 7.5), Vector3(7.5, 0.2, 7.5),
]


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	_ping_timer = Timer.new()
	_ping_timer.wait_time = 1.0
	_ping_timer.timeout.connect(_on_ping_tick)
	add_child(_ping_timer)


func host(port: int) -> bool:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_PLAYERS - 1)
	if err != OK:
		net_error.emit("Failed to listen on port %d (error %d)" % [port, err])
		return false
	multiplayer.multiplayer_peer = peer
	active = true
	print("[net] hosting on port %d" % port)
	game_started.emit()  # main builds the world before we spawn anything
	_register_player(1, my_name)
	player_pings[1] = 0
	_ping_timer.start()
	return true


func join(ip: String, port: int) -> bool:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, port)
	if err != OK:
		net_error.emit("Bad address %s:%d (error %d)" % [ip, port, err])
		return false
	multiplayer.multiplayer_peer = peer
	print("[net] connecting to %s:%d ..." % [ip, port])
	return true


func report_rtt(ms: int) -> void:
	last_rtt = ms
	rtt_measured.emit(ms)


# -------------------------------------------------- connection signals

func _on_connected_to_server() -> void:
	active = true
	print("[net] connected, my peer id = %d" % multiplayer.get_unique_id())
	if autotest:
		print("SMOKE: client connected to server, id=%d" % multiplayer.get_unique_id())
	game_started.emit()  # builds world synchronously, so RPC targets exist
	rpc_id(1, "rpc_register", my_name)
	_ping_timer.start()


func _on_connection_failed() -> void:
	multiplayer.multiplayer_peer = null
	net_error.emit("Connection failed.")


func _on_server_disconnected() -> void:
	_shutdown("Disconnected from server.")


func _on_peer_connected(id: int) -> void:
	if multiplayer.is_server():
		print("[net] peer connected: %d" % id)
		if autotest:
			print("SMOKE: server saw peer %d connect" % id)


func _on_peer_disconnected(id: int) -> void:
	if multiplayer.is_server() and player_names.has(id):
		rpc("rpc_despawn_player", id)


func _shutdown(msg: String) -> void:
	active = false
	_ping_timer.stop()
	multiplayer.multiplayer_peer = null
	player_names.clear()
	player_pings.clear()
	player_spawns.clear()
	_spawn_count = 0
	last_rtt = -1
	session_ended.emit(msg)


# -------------------------------------------------- player registry / spawning

## Client -> server: "here's my name, spawn me".
@rpc("any_peer", "call_remote", "reliable")
func rpc_register(pname: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	# Catch the newcomer up on everyone who already exists.
	for pid in player_names:
		rpc_id(id, "rpc_spawn_player", pid, player_names[pid], player_spawns[pid])
	_register_player(id, pname)
	var dungeon := get_tree().get_first_node_in_group("dungeon")
	if dungeon:
		dungeon.send_full_state_to(id)


func _register_player(id: int, pname: String) -> void:
	var spawn: Vector3 = _spawn_points[_spawn_count % _spawn_points.size()]
	_spawn_count += 1
	rpc("rpc_spawn_player", id, pname, spawn)


## Server -> everyone (incl. itself): create a player capsule.
@rpc("authority", "call_local", "reliable")
func rpc_spawn_player(id: int, pname: String, spawn: Vector3) -> void:
	player_names[id] = pname
	player_spawns[id] = spawn
	var world := get_tree().get_first_node_in_group("world")
	if world:
		world.spawn_player(id, pname, spawn)
	players_changed.emit()
	if autotest:
		print("SMOKE: spawned player %d (%s) at %s" % [id, pname, str(spawn)])


@rpc("authority", "call_local", "reliable")
func rpc_despawn_player(id: int) -> void:
	player_names.erase(id)
	player_pings.erase(id)
	player_spawns.erase(id)
	var world := get_tree().get_first_node_in_group("world")
	if world and world.players_root and world.players_root.has_node(str(id)):
		world.players_root.get_node(str(id)).queue_free()
	players_changed.emit()


# -------------------------------------------------- ping (1 Hz)

func _on_ping_tick() -> void:
	if not active:
		return
	if multiplayer.is_server():
		rpc("rpc_ping_table", player_pings)
	else:
		rpc_id(1, "rpc_ping", Time.get_ticks_msec())


@rpc("any_peer", "call_remote", "reliable")
func rpc_ping(client_ts: int) -> void:
	if multiplayer.is_server():
		rpc_id(multiplayer.get_remote_sender_id(), "rpc_pong", client_ts)


@rpc("authority", "call_remote", "reliable")
func rpc_pong(client_ts: int) -> void:
	var ping := Time.get_ticks_msec() - client_ts
	player_pings[multiplayer.get_unique_id()] = ping
	rpc_id(1, "rpc_report_ping", ping)


@rpc("any_peer", "call_remote", "reliable")
func rpc_report_ping(ping: int) -> void:
	if multiplayer.is_server():
		player_pings[multiplayer.get_remote_sender_id()] = ping


@rpc("authority", "call_remote", "reliable")
func rpc_ping_table(table: Dictionary) -> void:
	player_pings = table
	players_changed.emit()


# -------------------------------------------------- autotest coordination

@rpc("any_peer", "call_remote", "reliable")
func rpc_autotest_client_done(passed: bool) -> void:
	if not multiplayer.is_server():
		return
	print("SERVER AUTOTEST: client reported %s" % ("PASS" if passed else "FAIL"))
	await get_tree().create_timer(0.5).timeout
	get_tree().quit(0 if passed else 1)
