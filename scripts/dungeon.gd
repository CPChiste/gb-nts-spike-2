extends Node3D
## Server-authoritative dungeon: gray-box geometry, doors, zone lights, spike
## trap, and dummy patrolling heroes.
##
## All state mutations flow through request_action():
##   client -> rpc_request_action(action, ts) on the server (peer 1)
##   server -> applies via broadcast rpc_set_*(...)  (call_local, reliable)
##   server -> rpc_action_ack(ts) back to the actor, which computes the RTT.
## Hero positions are simulated only on the server and streamed to clients
## with an unreliable RPC at hero_broadcast_hz.

@export var hero_speed := 2.2          # m/s patrol speed
@export var trap_duration := 1.2       # seconds spikes stay up
@export var door_slide_speed := 3.0    # m/s door slide animation
@export var hero_broadcast_hz := 10.0  # hero state replication rate

const TRAP_DELAYS := [0.0, 0.5, 1.0, 2.0]  # arming-delay slider stops (s)

const FLOOR_Y := -5.0        # dungeon floor top (control room floor is y=0)
const HERO_Y := -4.3
const DOOR_CLOSED_Y := -3.8
const DOOR_OPEN_Y := -6.3    # slid down into the floor
const SPIKES_DOWN_Y := -6.3
const SPIKES_UP_Y := -4.4
const TRAP_X := 4.0          # trap sits in the north corridor, in glass view
const TRAP_Z := -4.0

# ---- replicated state (server writes, everyone receives via rpc_set_*) ----
var door_open := [true, false]        # 0 = North door, 1 = South door
var light_on := [true, true, true]    # 0 = North, 1 = South, 2 = East zone
var trap_delay_index := 0
var spikes_up := false
var cam_index := 0

var _doors: Array = []
var _door_blocks := [Vector3(0, 0, -4), Vector3(0, 0, 4)]
var _zone_lights: Array = []
var _zone_tiles: Array = []
var _spikes: MeshInstance3D
var _trap_busy := false
var _heroes: Array = []
var _hero_accum := 0.0


func _ready() -> void:
	add_to_group("dungeon")
	_build_geometry()
	_build_heroes()


# -------------------------------------------------- panel action flow

## Entry point used by players (and the autotest). Runs on the local peer.
func request_action(action: Dictionary) -> void:
	if multiplayer.is_server():
		_apply_action(action, 1)
		Net.report_rtt(0)  # host applies locally, effectively instant
	else:
		rpc_id(1, "rpc_request_action", action, Time.get_ticks_msec())


@rpc("any_peer", "call_remote", "reliable")
func rpc_request_action(action: Dictionary, client_ts: int) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	_apply_action(action, sender)
	rpc_id(sender, "rpc_action_ack", client_ts)


@rpc("authority", "call_remote", "reliable")
func rpc_action_ack(client_ts: int) -> void:
	Net.report_rtt(Time.get_ticks_msec() - client_ts)


## Server only: mutate state and broadcast the result to everyone.
func _apply_action(action: Dictionary, actor_id: int) -> void:
	var kind := str(action.get("type", ""))
	match kind:
		"door":
			var di := int(action.get("index", 0)) % door_open.size()
			rpc("rpc_set_door", di, not door_open[di])
		"light":
			var li := int(action.get("index", 0)) % light_on.size()
			rpc("rpc_set_light", li, not light_on[li])
		"trap_delay":
			rpc("rpc_set_trap_delay", (trap_delay_index + 1) % TRAP_DELAYS.size())
		"trap_trigger":
			_fire_trap()
		"camera":
			rpc("rpc_set_camera", (cam_index + 1) % 3)
	if Net.autotest:
		print("SMOKE: server applied action %s from peer %d" % [str(action), actor_id])


func _fire_trap() -> void:
	if _trap_busy:
		return
	_trap_busy = true
	var delay: float = TRAP_DELAYS[trap_delay_index]
	if delay > 0.0:
		await get_tree().create_timer(delay).timeout
	rpc("rpc_set_spikes", true)
	await get_tree().create_timer(trap_duration).timeout
	rpc("rpc_set_spikes", false)
	_trap_busy = false


## Server -> new client: replay the whole current state after it registers.
func send_full_state_to(peer_id: int) -> void:
	for i in door_open.size():
		rpc_id(peer_id, "rpc_set_door", i, door_open[i])
	for i in light_on.size():
		rpc_id(peer_id, "rpc_set_light", i, light_on[i])
	rpc_id(peer_id, "rpc_set_trap_delay", trap_delay_index)
	rpc_id(peer_id, "rpc_set_spikes", spikes_up)
	rpc_id(peer_id, "rpc_set_camera", cam_index)


# -------------------------------------------------- replicated setters

@rpc("authority", "call_local", "reliable")
func rpc_set_door(i: int, v: bool) -> void:
	door_open[i] = v


@rpc("authority", "call_local", "reliable")
func rpc_set_light(i: int, v: bool) -> void:
	light_on[i] = v


@rpc("authority", "call_local", "reliable")
func rpc_set_trap_delay(idx: int) -> void:
	trap_delay_index = idx


@rpc("authority", "call_local", "reliable")
func rpc_set_spikes(v: bool) -> void:
	spikes_up = v


@rpc("authority", "call_local", "reliable")
func rpc_set_camera(idx: int) -> void:
	cam_index = idx


func get_trap_delay() -> float:
	return TRAP_DELAYS[trap_delay_index]


func get_hero_pos(i: int) -> Vector3:
	return _heroes[i].node.position


# -------------------------------------------------- simulation + visuals

func _physics_process(delta: float) -> void:
	_update_visuals(delta)
	if multiplayer.is_server():
		for h in _heroes:
			_step_hero(h, delta)
		_hero_accum += delta
		if _hero_accum >= 1.0 / hero_broadcast_hz:
			_hero_accum = 0.0
			var states := []
			for h in _heroes:
				states.append([h.node.position, h.hit > 0.0])
			rpc("rpc_hero_states", states)
	else:
		for h in _heroes:
			h.node.position = h.node.position.lerp(h.target, minf(1.0, delta * 8.0))


@rpc("authority", "call_remote", "unreliable")
func rpc_hero_states(states: Array) -> void:
	for i in mini(states.size(), _heroes.size()):
		_heroes[i].target = states[i][0]
		_heroes[i].hit_visual = states[i][1]


func _step_hero(h: Dictionary, delta: float) -> void:
	if h.hit > 0.0:
		h.hit -= delta
		h.hit_visual = h.hit > 0.0
		return  # briefly stunned by the trap
	var wp: Vector3 = h.waypoints[h.wp]
	var to: Vector3 = wp - (h.node.position as Vector3)
	to.y = 0.0
	if to.length() < 0.25:
		h.wp = (h.wp + 1) % h.waypoints.size()
		return
	var dir: Vector3 = to.normalized()
	var next: Vector3 = (h.node.position as Vector3) + dir * hero_speed * delta
	if _blocked_by_door(next):
		return  # wait politely at the closed door
	h.node.position = next
	if spikes_up and Vector2(next.x - TRAP_X, next.z - TRAP_Z).length() < 1.4:
		h.hit = 1.0
		h.hit_visual = true
		h.node.position -= dir * 2.0  # knocked back


func _blocked_by_door(p: Vector3) -> bool:
	for i in _doors.size():
		if door_open[i]:
			continue
		var blk: Vector3 = _door_blocks[i]
		if absf(p.x - blk.x) < 0.8 and absf(p.z - blk.z) < 2.2:
			return true
	return false


func _update_visuals(delta: float) -> void:
	for i in _doors.size():
		var ty := DOOR_OPEN_Y if door_open[i] else DOOR_CLOSED_Y
		var d: MeshInstance3D = _doors[i]
		d.position.y = move_toward(d.position.y, ty, door_slide_speed * delta)
	for i in _zone_lights.size():
		var lit: bool = light_on[i]
		_zone_lights[i].visible = lit
		var mat := _zone_tiles[i].material_override as StandardMaterial3D
		mat.emission_energy_multiplier = 1.0 if lit else 0.0
	var sy := SPIKES_UP_Y if spikes_up else SPIKES_DOWN_Y
	_spikes.position.y = move_toward(_spikes.position.y, sy, 8.0 * delta)
	for h in _heroes:
		var m: StandardMaterial3D = h.mat
		m.albedo_color = Color(1.0, 0.15, 0.15) if h.hit_visual else h.base_color


# -------------------------------------------------- gray-box construction

func _build_geometry() -> void:
	var floor_mat := Graybox.material(Color(0.24, 0.24, 0.27))
	var wall_mat := Graybox.material(Color(0.33, 0.32, 0.35))

	# 20 x 12 footprint, ring corridor around a solid central island
	Graybox.box(self, Vector3(0, FLOOR_Y - 0.2, 0), Vector3(20, 0.4, 12), floor_mat)
	Graybox.box(self, Vector3(0, -3.75, -6.2), Vector3(20.8, 2.5, 0.4), wall_mat)
	Graybox.box(self, Vector3(0, -3.75, 6.2), Vector3(20.8, 2.5, 0.4), wall_mat)
	Graybox.box(self, Vector3(-10.2, -3.75, 0), Vector3(0.4, 2.5, 12.8), wall_mat)
	Graybox.box(self, Vector3(10.2, -3.75, 0), Vector3(0.4, 2.5, 12.8), wall_mat)
	Graybox.box(self, Vector3(0, -3.75, 0), Vector3(12, 2.5, 4), wall_mat)

	# doors: slabs across the north/south corridors that sink into the floor
	var door_mat := Graybox.material(Color(0.78, 0.45, 0.15))
	var door_names := ["NORTH DOOR", "SOUTH DOOR"]
	for i in _door_blocks.size():
		var blk: Vector3 = _door_blocks[i]
		var door := Graybox.box(self, Vector3(blk.x, DOOR_CLOSED_Y, blk.z), Vector3(0.5, 2.4, 4.0), door_mat, false)
		door.position.y = DOOR_OPEN_Y if door_open[i] else DOOR_CLOSED_Y
		_doors.append(door)
		Graybox.label3d(self, Vector3(blk.x, -2.2, blk.z), door_names[i], 64)

	# lit zones: an OmniLight plus an emissive floor tile per zone
	var zone_defs := [
		["ZONE N", Vector3(-4, 0, -4)],
		["ZONE S", Vector3(0, 0, 4)],
		["ZONE E", Vector3(8, 0, 0)],
	]
	for zd in zone_defs:
		var zp: Vector3 = zd[1]
		var l := OmniLight3D.new()
		l.position = Vector3(zp.x, -3.0, zp.z)
		l.light_energy = 2.5
		l.omni_range = 7.0
		l.light_color = Color(1.0, 0.95, 0.8)
		add_child(l)
		_zone_lights.append(l)
		var tile := Graybox.box(self, Vector3(zp.x, FLOOR_Y + 0.03, zp.z), Vector3(3.4, 0.06, 3.4), Graybox.material(Color(0.85, 0.8, 0.45), true), false)
		_zone_tiles.append(tile)
		Graybox.label3d(self, Vector3(zp.x, -2.4, zp.z), zd[0], 56)

	# dim always-on filler so unlit areas are gloomy, not pitch black
	var filler := OmniLight3D.new()
	filler.position = Vector3(-8, -3, 0)
	filler.light_energy = 0.6
	filler.omni_range = 8.0
	add_child(filler)

	# spike trap in the north corridor (visible through the glass floor)
	Graybox.box(self, Vector3(TRAP_X, FLOOR_Y + 0.02, TRAP_Z), Vector3(2.4, 0.05, 2.4), Graybox.material(Color(0.16, 0.05, 0.05)), false)
	_spikes = Graybox.box(self, Vector3(TRAP_X, SPIKES_DOWN_Y, TRAP_Z), Vector3(1.8, 1.6, 1.8), Graybox.material(Color(0.85, 0.2, 0.2), true), false)
	Graybox.label3d(self, Vector3(TRAP_X, -2.6, TRAP_Z), "SPIKE TRAP", 56)


func _build_heroes() -> void:
	# ring corridor centerline waypoints; A clockwise, B counter-clockwise
	var ring_a := [
		Vector3(8, HERO_Y, -4), Vector3(-8, HERO_Y, -4),
		Vector3(-8, HERO_Y, 4), Vector3(8, HERO_Y, 4),
	]
	var ring_b := [
		Vector3(8, HERO_Y, 4), Vector3(8, HERO_Y, -4),
		Vector3(-8, HERO_Y, -4), Vector3(-8, HERO_Y, 4),
	]
	_spawn_hero("Hero A", Color(0.3, 0.6, 0.95), ring_a)
	_spawn_hero("Hero B", Color(0.4, 0.9, 0.5), ring_b)


func _spawn_hero(hero_name: String, color: Color, waypoints: Array) -> void:
	var body := Node3D.new()
	body.position = waypoints[0]
	add_child(body)
	var mesh := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.32
	cap.height = 1.4
	mesh.mesh = cap
	var mat := Graybox.material(color)
	mesh.material_override = mat
	body.add_child(mesh)
	Graybox.label3d(body, Vector3(0, 1.2, 0), hero_name, 56)
	_heroes.append({
		"node": body,
		"mat": mat,
		"base_color": mat.albedo_color,
		"waypoints": waypoints,
		"wp": 1,
		"hit": 0.0,
		"hit_visual": false,
		"target": body.position,
	})
