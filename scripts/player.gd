extends CharacterBody3D
## First-person player capsule. The owning peer has multiplayer authority and
## simulates its own movement; everyone else interpolates toward the state it
## broadcasts (20 Hz unreliable RPC).

@export var move_speed := 4.5
@export var mouse_sensitivity := 0.0025
@export var sync_hz := 20.0
@export var interact_range := 3.0

var player_name := "?"

var _head: Node3D
var _cam: Camera3D
var _label: Label3D
var _pitch := 0.0
var _gravity := 18.0
var _sync_accum := 0.0
var _sync_started := false
var _target_pos := Vector3.ZERO
var _target_yaw := 0.0
var _target_pitch := 0.0
var _current_target: Node = null


func _ready() -> void:
	_build_body()
	_target_pos = position
	_target_yaw = rotation.y
	if is_multiplayer_authority():
		_cam.current = true
		_label.visible = false
		if DisplayServer.get_name() != "headless":
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		_start_sync()


func _start_sync() -> void:
	# tiny grace period so the reliable spawn RPC lands everywhere first
	await get_tree().create_timer(0.5).timeout
	_sync_started = true


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, -1.4, 1.4)
		_head.rotation.x = _pitch
	elif event.is_action_pressed("ui_cancel"):
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	elif event is InputEventMouseButton and event.pressed \
			and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED \
			and DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _physics_process(delta: float) -> void:
	if is_multiplayer_authority():
		if not is_on_floor():
			velocity.y -= _gravity * delta
		var iv := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		var dir := transform.basis * Vector3(iv.x, 0.0, iv.y)
		if dir.length() > 1.0:
			dir = dir.normalized()
		velocity.x = dir.x * move_speed
		velocity.z = dir.z * move_speed
		move_and_slide()
		_update_interaction()
		if _sync_started:
			_sync_accum += delta
			if _sync_accum >= 1.0 / sync_hz:
				_sync_accum = 0.0
				# Only send to peers that have finished spawn registration,
				# so late joiners don't get RPCs before their Players/* nodes exist.
				var my_id := multiplayer.get_unique_id()
				for peer_id in Net.player_names:
					if int(peer_id) != my_id:
						rpc_id(int(peer_id), "rpc_sync_state", position, rotation.y, _pitch)
	else:
		position = position.lerp(_target_pos, minf(1.0, delta * 12.0))
		rotation.y = lerp_angle(rotation.y, _target_yaw, minf(1.0, delta * 12.0))
		_head.rotation.x = lerp_angle(_head.rotation.x, _target_pitch, minf(1.0, delta * 12.0))


@rpc("authority", "call_remote", "unreliable_ordered")
func rpc_sync_state(pos: Vector3, yaw: float, pitch: float) -> void:
	_target_pos = pos
	_target_yaw = yaw
	_target_pitch = pitch


# -------------------------------------------------- interaction

func _update_interaction() -> void:
	var hud: Node = get_tree().get_first_node_in_group("hud")
	var dungeon: Node = get_tree().get_first_node_in_group("dungeon")

	_current_target = null
	var space := get_world_3d().direct_space_state
	var from := _cam.global_position
	var to := from - _cam.global_transform.basis.z * interact_range
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	if hit.has("collider") and hit.collider is Node:
		var n := hit.collider as Node
		if n.is_in_group("interactable"):
			_current_target = n

	if hud:
		if _current_target:
			hud.set_prompt("[E] %s" % str(_current_target.get_meta("label")))
		else:
			hud.set_prompt("")
		hud.set_panel_hint(_nearest_panel_name())

	if _current_target and Input.is_action_just_pressed("interact") and dungeon:
		dungeon.request_action(_current_target.get_meta("action"))


func _nearest_panel_name() -> String:
	var best := ""
	var best_d := 3.2
	for desk in get_tree().get_nodes_in_group("panel_desk"):
		var dp: Vector3 = desk.global_position
		var d := Vector2(dp.x - global_position.x, dp.z - global_position.z).length()
		if d < best_d:
			best_d = d
			best = str(desk.get_meta("panel_name"))
	return best


# -------------------------------------------------- body construction

func _build_body() -> void:
	var mesh := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.35
	cap.height = 1.7
	mesh.mesh = cap
	mesh.position = Vector3(0, 0.85, 0)
	var hue := fmod(float(name.to_int()) * 0.173, 1.0)
	mesh.material_override = Graybox.material(Color.from_hsv(hue, 0.55, 0.9))
	add_child(mesh)

	# dark "visor" so remote players' facing direction is readable
	var visor := MeshInstance3D.new()
	var vb := BoxMesh.new()
	vb.size = Vector3(0.32, 0.12, 0.1)
	visor.mesh = vb
	visor.position = Vector3(0, 1.45, -0.32)
	visor.material_override = Graybox.material(Color(0.05, 0.05, 0.08))
	add_child(visor)

	var col := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.35
	shape.height = 1.7
	col.shape = shape
	col.position = Vector3(0, 0.85, 0)
	add_child(col)

	_head = Node3D.new()
	_head.position = Vector3(0, 1.55, 0)
	add_child(_head)
	_cam = Camera3D.new()
	_head.add_child(_cam)

	_label = Graybox.label3d(self, Vector3(0, 2.15, 0), player_name, 64)
