extends Node3D
## Builds the gray-box control room (floor with a glass observation window,
## walls, 4 interaction panels, security monitor) and hosts the Dungeon and
## the Players container. Everything is generated in code — no scene files.

const DungeonScript := preload("res://scripts/dungeon.gd")
const PlayerScript := preload("res://scripts/player.gd")

var players_root: Node3D
var dungeon: Node3D

var _monitor_view: SubViewport
var _monitor_cam: Camera3D
var _applied_cam := -1
var _delay_label: Label3D

# monitor camera presets: [position, look-at target] in world space
var _cam_presets := [
	[Vector3(0.0, -1.0, 0.01), Vector3(0, -5.0, 0)],       # 0 overhead
	[Vector3(9.0, -3.0, -4.0), Vector3(0, -4.4, -4.0)],    # 1 north corridor (trap + door)
	[Vector3(8.0, -2.8, 4.5), Vector3(8.0, -4.6, -1.0)],   # 2 east corridor
]


func _ready() -> void:
	add_to_group("world")
	_build_environment()
	_build_control_room()

	dungeon = Node3D.new()
	dungeon.set_script(DungeonScript)
	dungeon.name = "Dungeon"
	add_child(dungeon)

	_build_panels()

	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)


func spawn_player(id: int, pname: String, pos: Vector3) -> void:
	if players_root.has_node(str(id)):
		return
	var p := CharacterBody3D.new()
	p.set_script(PlayerScript)
	p.name = str(id)
	p.set_multiplayer_authority(id)
	p.player_name = pname
	p.position = pos
	players_root.add_child(p)


func _process(_delta: float) -> void:
	if dungeon == null:
		return
	if _applied_cam != dungeon.cam_index:
		_applied_cam = dungeon.cam_index
		var preset: Array = _cam_presets[_applied_cam % _cam_presets.size()]
		_monitor_cam.position = preset[0]
		_monitor_cam.look_at(preset[1], Vector3.UP)
	_delay_label.text = "delay: %.1f s" % dungeon.get_trap_delay()


# -------------------------------------------------- environment + room shell

func _build_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.02, 0.03)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.25
	we.environment = env
	add_child(we)


func _build_control_room() -> void:
	var floor_mat := Graybox.material(Color(0.36, 0.37, 0.41))
	var wall_mat := Graybox.material(Color(0.46, 0.47, 0.51))

	# 18 x 18 floor with a 12 x 8 glass window in the middle (dungeon below)
	Graybox.box(self, Vector3(0, -0.2, -6.5), Vector3(18, 0.4, 5), floor_mat)
	Graybox.box(self, Vector3(0, -0.2, 6.5), Vector3(18, 0.4, 5), floor_mat)
	Graybox.box(self, Vector3(-7.5, -0.2, 0), Vector3(3, 0.4, 8), floor_mat)
	Graybox.box(self, Vector3(7.5, -0.2, 0), Vector3(3, 0.4, 8), floor_mat)
	var glass := Graybox.material(Color(0.55, 0.75, 0.9), false, 0.12)
	Graybox.box(self, Vector3(0, -0.1, 0), Vector3(12, 0.2, 8), glass)

	# walls + ceiling
	Graybox.box(self, Vector3(0, 1.75, -9.2), Vector3(18.8, 3.5, 0.4), wall_mat)
	Graybox.box(self, Vector3(0, 1.75, 9.2), Vector3(18.8, 3.5, 0.4), wall_mat)
	Graybox.box(self, Vector3(-9.2, 1.75, 0), Vector3(0.4, 3.5, 18.8), wall_mat)
	Graybox.box(self, Vector3(9.2, 1.75, 0), Vector3(0.4, 3.5, 18.8), wall_mat)
	Graybox.box(self, Vector3(0, 3.7, 0), Vector3(18.8, 0.4, 18.8), wall_mat)

	for p in [Vector3(-4, 3.2, -4), Vector3(4, 3.2, -4), Vector3(-4, 3.2, 4), Vector3(4, 3.2, 4)]:
		var l := OmniLight3D.new()
		l.position = p
		l.light_energy = 1.2
		l.omni_range = 10.0
		add_child(l)


# -------------------------------------------------- panels

func _build_panels() -> void:
	var lights_desk := _make_desk(Vector3(-6.6, 0, 0), "LIGHTS PANEL", Color(0.9, 0.8, 0.2))
	_make_button(lights_desk, Vector3(-0.55, 1.15, 0), Color(0.9, 0.8, 0.2), "N Light", {"type": "light", "index": 0})
	_make_button(lights_desk, Vector3(0.0, 1.15, 0), Color(0.9, 0.8, 0.2), "S Light", {"type": "light", "index": 1})
	_make_button(lights_desk, Vector3(0.55, 1.15, 0), Color(0.9, 0.8, 0.2), "E Light", {"type": "light", "index": 2})

	var doors_desk := _make_desk(Vector3(6.6, 0, 0), "DOORS PANEL", Color(0.2, 0.7, 0.9))
	_make_button(doors_desk, Vector3(-0.4, 1.15, 0), Color(0.2, 0.7, 0.9), "N Door", {"type": "door", "index": 0})
	_make_button(doors_desk, Vector3(0.4, 1.15, 0), Color(0.2, 0.7, 0.9), "S Door", {"type": "door", "index": 1})

	var trap_desk := _make_desk(Vector3(0, 0, 4.8), "TRAP PANEL", Color(0.9, 0.25, 0.2))
	_make_button(trap_desk, Vector3(-0.45, 1.15, 0), Color(0.9, 0.2, 0.2), "TRIGGER", {"type": "trap_trigger"})
	_make_button(trap_desk, Vector3(0.45, 1.15, 0), Color(0.9, 0.55, 0.2), "Arm Delay", {"type": "trap_delay"})
	_delay_label = Graybox.label3d(trap_desk, Vector3(0.45, 1.62, 0), "delay: 0.0 s", 36)

	var cam_desk := _make_desk(Vector3(0, 0, -4.8), "CAMERA PANEL", Color(0.3, 0.9, 0.4))
	_make_button(cam_desk, Vector3(0, 1.15, 0), Color(0.3, 0.9, 0.4), "Next Camera", {"type": "camera"})
	_build_monitor(cam_desk)


func _make_desk(pos: Vector3, panel_name: String, color: Color) -> Node3D:
	var desk := Node3D.new()
	desk.position = pos
	add_child(desk)
	desk.look_at(Vector3(0, pos.y, 0), Vector3.UP)  # local -Z faces room center
	Graybox.box(desk, Vector3(0, 0.5, 0), Vector3(1.8, 1.0, 0.7), Graybox.material(Color(0.2, 0.21, 0.24)))
	Graybox.box(desk, Vector3(0, 1.02, 0), Vector3(1.8, 0.06, 0.7), Graybox.material(color, true), false)
	desk.add_to_group("panel_desk")
	desk.set_meta("panel_name", panel_name)
	Graybox.label3d(desk, Vector3(0, 1.95, 0), panel_name, 88)
	return desk


func _make_button(desk: Node3D, local_pos: Vector3, color: Color, text: String, action: Dictionary) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.position = local_pos
	desk.add_child(b)
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(0.3, 0.2, 0.3)
	cs.shape = sh
	b.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.3, 0.2, 0.3)
	mi.mesh = bm
	mi.material_override = Graybox.material(color, true)
	b.add_child(mi)
	b.add_to_group("interactable")
	b.set_meta("action", action)
	b.set_meta("label", text)
	Graybox.label3d(b, Vector3(0, 0.3, 0), text, 32)
	return b


# security monitor: SubViewport camera in the dungeon rendered onto a quad
func _build_monitor(cam_desk: Node3D) -> void:
	_monitor_view = SubViewport.new()
	_monitor_view.size = Vector2i(320, 180)
	_monitor_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_monitor_view)
	_monitor_cam = Camera3D.new()
	_monitor_view.add_child(_monitor_cam)

	Graybox.box(cam_desk, Vector3(0, 1.4, -0.5), Vector3(0.12, 0.9, 0.12), Graybox.material(Color(0.12, 0.12, 0.14)), false)
	Graybox.box(cam_desk, Vector3(0, 2.0, -0.55), Vector3(1.9, 1.2, 0.08), Graybox.material(Color(0.1, 0.1, 0.12)), false)
	var screen := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(1.7, 1.0)
	screen.mesh = quad
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.albedo_texture = _monitor_view.get_texture()
	screen.material_override = smat
	screen.position = Vector3(0, 2.0, -0.5)  # faces local +Z, i.e. the player
	cam_desk.add_child(screen)
	# Share the main World3D so the SubViewport camera sees the dungeon.
	_monitor_view.world_3d = get_world_3d()
