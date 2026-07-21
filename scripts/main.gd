extends Node
## Entry point: parses CLI args (--server / --client <ip> / --port / --name /
## --autotest), shows the connect menu, and builds the world + HUD once a
## session starts.

const WorldScript := preload("res://scripts/world.gd")
const HudScript := preload("res://scripts/hud.gd")
const AutotestScript := preload("res://scripts/autotest.gd")

var menu: Control
var status_label: Label
var world: Node3D
var hud: CanvasLayer


func _ready() -> void:
	_setup_input_actions()
	Net.game_started.connect(_on_game_started)
	Net.net_error.connect(_on_net_error)
	Net.session_ended.connect(_on_session_ended)

	var args := OS.get_cmdline_user_args()
	var port := Net.DEFAULT_PORT
	var run_server := false
	var client_ip := ""
	var autotest := false
	var pname := ""
	var i := 0
	while i < args.size():
		match args[i]:
			"--server":
				run_server = true
			"--client":
				if i + 1 < args.size():
					i += 1
					client_ip = args[i]
			"--port":
				if i + 1 < args.size():
					i += 1
					port = int(args[i])
			"--name":
				if i + 1 < args.size():
					i += 1
					pname = args[i]
			"--autotest":
				autotest = true
		i += 1

	Net.autotest = autotest
	if autotest:
		var at := Node.new()
		at.set_script(AutotestScript)
		at.name = "Autotest"
		at.is_server_side = run_server
		add_child(at)

	if run_server:
		Net.my_name = pname if pname != "" else "HOST"
		Net.host(port)
	elif client_ip != "":
		Net.my_name = pname if pname != "" else "CLIENT-%03d" % (randi() % 1000)
		Net.join(client_ip, port)
	else:
		_build_menu()


func _on_game_started() -> void:
	if menu:
		menu.queue_free()
		menu = null
	world = Node3D.new()
	world.set_script(WorldScript)
	world.name = "World"
	add_child(world)
	hud = CanvasLayer.new()
	hud.set_script(HudScript)
	hud.name = "HUD"
	add_child(hud)


func _on_session_ended(msg: String) -> void:
	if world:
		world.queue_free()
		world = null
	if hud:
		hud.queue_free()
		hud = null
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if menu == null:
		_build_menu()
	status_label.text = msg


func _on_net_error(msg: String) -> void:
	if status_label:
		status_label.text = msg
	print("[net] error: %s" % msg)


# -------------------------------------------------- menu UI

func _build_menu() -> void:
	menu = Control.new()
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(menu)

	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.09, 0.12)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	menu.add_child(bg)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.add_theme_constant_override("separation", 10)
	menu.add_child(box)

	var title := Label.new()
	title.text = "SPIKE 2 — NETWORKED CONTROL ROOM"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 22)
	box.add_child(title)

	var sub := Label.new()
	sub.text = "4-player co-op dungeon staff prototype"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.modulate = Color(1, 1, 1, 0.6)
	box.add_child(sub)

	box.add_child(HSeparator.new())

	var name_edit := LineEdit.new()
	name_edit.text = "Player%03d" % (randi() % 1000)
	name_edit.placeholder_text = "Your name"
	box.add_child(name_edit)

	var port_edit := LineEdit.new()
	port_edit.text = str(Net.DEFAULT_PORT)
	port_edit.placeholder_text = "Port"
	box.add_child(port_edit)

	var host_btn := Button.new()
	host_btn.text = "HOST (listen on port)"
	box.add_child(host_btn)

	box.add_child(HSeparator.new())

	var ip_edit := LineEdit.new()
	ip_edit.text = "127.0.0.1"
	ip_edit.placeholder_text = "Host IP"
	box.add_child(ip_edit)

	var join_btn := Button.new()
	join_btn.text = "JOIN"
	box.add_child(join_btn)

	status_label = Label.new()
	status_label.text = "WASD + mouse to move, E to use panels, Esc frees the mouse."
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(360, 0)
	box.add_child(status_label)

	host_btn.pressed.connect(func() -> void:
		Net.my_name = _clean_name(name_edit.text, "Host")
		status_label.text = "Starting host..."
		if not Net.host(int(port_edit.text)):
			pass  # error text set via net_error signal
	)
	join_btn.pressed.connect(func() -> void:
		Net.my_name = _clean_name(name_edit.text, "Guest")
		status_label.text = "Connecting to %s:%s ..." % [ip_edit.text, port_edit.text]
		Net.join(ip_edit.text.strip_edges(), int(port_edit.text))
	)


func _clean_name(raw: String, fallback: String) -> String:
	var n := raw.strip_edges()
	return n if n != "" else fallback


# -------------------------------------------------- input map (built in code)

func _setup_input_actions() -> void:
	_add_key("move_forward", KEY_W)
	_add_key("move_back", KEY_S)
	_add_key("move_left", KEY_A)
	_add_key("move_right", KEY_D)
	_add_key("interact", KEY_E)


func _add_key(action: String, key: Key) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action)
	var ev := InputEventKey.new()
	ev.physical_keycode = key
	InputMap.action_add_event(action, ev)
