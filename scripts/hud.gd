extends CanvasLayer
## Minimal HUD: player list with pings, last panel-action RTT, interaction
## prompt, "you are at: <panel>" hint, and a crosshair.

var _players_label: Label
var _rtt_label: Label
var _prompt_label: Label
var _panel_label: Label


func _ready() -> void:
	add_to_group("hud")
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_players_label = Label.new()
	_players_label.position = Vector2(12, 10)
	_players_label.add_theme_font_size_override("font_size", 16)
	root.add_child(_players_label)

	_rtt_label = Label.new()
	_rtt_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_rtt_label.offset_left = -420
	_rtt_label.offset_right = -12
	_rtt_label.offset_top = 10
	_rtt_label.offset_bottom = 60
	_rtt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_rtt_label.add_theme_font_size_override("font_size", 16)
	root.add_child(_rtt_label)

	_prompt_label = Label.new()
	_prompt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt_label.offset_left = -320
	_prompt_label.offset_right = 320
	_prompt_label.offset_top = -150
	_prompt_label.offset_bottom = -115
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.add_theme_font_size_override("font_size", 22)
	_prompt_label.add_theme_color_override("font_color", Color(1.0, 0.95, 0.6))
	root.add_child(_prompt_label)

	_panel_label = Label.new()
	_panel_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_panel_label.offset_left = 12
	_panel_label.offset_right = 460
	_panel_label.offset_top = -40
	_panel_label.offset_bottom = -12
	_panel_label.add_theme_font_size_override("font_size", 16)
	root.add_child(_panel_label)

	var crosshair := Label.new()
	crosshair.text = "+"
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.grow_horizontal = Control.GROW_DIRECTION_BOTH
	crosshair.grow_vertical = Control.GROW_DIRECTION_BOTH
	crosshair.add_theme_font_size_override("font_size", 20)
	crosshair.modulate = Color(1, 1, 1, 0.55)
	root.add_child(crosshair)


func _process(_delta: float) -> void:
	if multiplayer.multiplayer_peer == null:
		return
	var my_id := multiplayer.get_unique_id()
	var lines := ["PLAYERS"]
	for id in Net.player_names:
		var tag := " (you)" if id == my_id else ""
		var ping_ms: int = Net.player_pings.get(id, -1)
		var ping_txt := "%d ms" % ping_ms if ping_ms >= 0 else "..."
		lines.append("  %s%s — %s" % [Net.player_names[id], tag, ping_txt])
	_players_label.text = "\n".join(lines)

	var rtt_txt := "—"
	if Net.last_rtt == 0:
		rtt_txt = "0 ms (host, local)"
	elif Net.last_rtt > 0:
		rtt_txt = "%d ms" % Net.last_rtt
	var my_ping: int = Net.player_pings.get(my_id, -1)
	var ping_line := "%d ms" % my_ping if my_ping >= 0 else "..."
	_rtt_label.text = "last action RTT: %s\nping to host: %s" % [rtt_txt, ping_line]


func set_prompt(text: String) -> void:
	_prompt_label.text = text


func set_panel_hint(panel_name: String) -> void:
	_panel_label.text = "you are at: %s" % panel_name if panel_name != "" else ""
