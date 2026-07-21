extends Node
## Headless network smoke test driver (enabled with --autotest).
## The client side runs scripted panel actions and verifies the replicated
## dungeon state; the server side just arms a watchdog and quits when the
## client reports its result (see Net.rpc_autotest_client_done).

var is_server_side := false

const WATCHDOG_S := 75.0


func _ready() -> void:
	_watchdog()
	if not is_server_side:
		_run_client()


func _watchdog() -> void:
	await get_tree().create_timer(WATCHDOG_S).timeout
	print("AUTOTEST RESULT: FAIL (watchdog timeout on %s)" % ("server" if is_server_side else "client"))
	get_tree().quit(1)


func _run_client() -> void:
	var ok := true

	var r := await _wait_for(func() -> bool: return Net.active, "client connected to server", 15.0)
	ok = ok and r
	if not r:
		_finish(false)
		return

	r = await _wait_for(_players_ready, "player spawn replicated (self + host visible)", 10.0)
	ok = ok and r

	var d: Node = get_tree().get_first_node_in_group("dungeon")
	if d == null:
		print("SMOKE FAIL: dungeon node not found on client")
		_finish(false)
		return

	# 1. hero patrol replication (server-simulated, streamed to us)
	var start_a: Vector3 = d.get_hero_pos(0)
	var start_b: Vector3 = d.get_hero_pos(1)
	var moved := func() -> bool:
		return d.get_hero_pos(0).distance_to(start_a) > 0.5 \
			or d.get_hero_pos(1).distance_to(start_b) > 0.5
	r = await _wait_for(moved, "hero patrol movement replicating to client", 8.0)
	ok = ok and r

	# 2. door panel action: client -> server apply -> replicate back
	var door_before: bool = d.door_open[0]
	d.request_action({"type": "door", "index": 0})
	r = await _wait_for(func() -> bool: return d.door_open[0] != door_before, "door 0 toggled by server and replicated back", 5.0)
	ok = ok and r
	print("SMOKE INFO: door action round-trip = %d ms" % Net.last_rtt)

	# 3. lights panel
	var light_before: bool = d.light_on[1]
	d.request_action({"type": "light", "index": 1})
	r = await _wait_for(func() -> bool: return d.light_on[1] != light_before, "light 1 toggled and replicated", 5.0)
	ok = ok and r

	# 4. spike trap
	d.request_action({"type": "trap_trigger"})
	r = await _wait_for(func() -> bool: return d.spikes_up, "spike trap fired and replicated", 5.0)
	ok = ok and r

	_finish(ok)


func _players_ready() -> bool:
	var world: Node = get_tree().get_first_node_in_group("world")
	if world == null:
		return false
	var players: Node = world.get_node_or_null("Players")
	if players == null:
		return false
	var have_self := players.has_node(str(multiplayer.get_unique_id()))
	return have_self and players.get_child_count() >= 2


func _wait_for(cond: Callable, label: String, timeout_s: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if cond.call():
			print("SMOKE PASS: %s" % label)
			return true
		await get_tree().create_timer(0.05).timeout
	print("SMOKE FAIL: %s" % label)
	return false


func _finish(passed: bool) -> void:
	print("AUTOTEST RESULT: %s" % ("PASS" if passed else "FAIL"))
	if Net.active:
		Net.rpc_id(1, "rpc_autotest_client_done", passed)
	await get_tree().create_timer(0.6).timeout
	get_tree().quit(0 if passed else 1)
