# Spike 2 — Networked Control Room Core

Ugly gray-box co-op prototype: up to 4 players in one shared control room, each at a different panel that affects a dungeon below. Answers one question:

> Do 4 people in one physical (virtual) control room, each at a different panel, feel like they're playing *together* — or like 4 solo operators who happen to share a room?

## Pass / fail

| Result | Signal |
|--------|--------|
| **PASS** | In a 15-min playtest, players spontaneously talk across panels ("open the left door — wait wait not yet") and at least one unprompted cross-panel coordination moment happens. |
| **FAIL** | Everyone silently tends their own panel → panels need shared dependencies before the concept works. |

This spike also measures **panel-input → dungeon-effect latency** over the real internet (HUD: `last action RTT` + per-player ping).

## Requirements

- Godot **4.7+** (`godot` on PATH; tested with 4.7.1 stable)
- Direct connect only (ENet). No matchmaking.

## How to host / join

### From the menu (normal play)

```bash
godot --path .
```

1. Enter a **player name**
2. **Host:** click HOST (listens on the port field, default `24565`)
3. **Join:** enter host IP + same port, click JOIN

Controls: **WASD** move, **mouse** look, **E** use panel button under the crosshair, **Esc** free the mouse.

### Two instances on one machine

```bash
# Terminal A — host
godot --path .

# Terminal B — client (join 127.0.0.1)
godot --path .
```

Or CLI (skips the menu):

```bash
godot --path . -- --server --name HOST --port 24565
godot --path . -- --client 127.0.0.1 --name Guest --port 24565
```

### Headless host (dedicated-ish)

```bash
godot --headless --path . -- --server --name HOST --port 24565
```

Then join from other machines with the host's LAN/public IP.

### Network smoke test (automated)

```bash
chmod +x run_smoke_test.sh
./run_smoke_test.sh
```

Launches headless host + client, scripts panel actions, prints `SMOKE PASS/FAIL` / `AUTOTEST RESULT: PASS|FAIL`.

## Panels

| Panel | Location | Actions |
|-------|----------|---------|
| **Lights** | West wall | Toggle North / South / East zone lights in the dungeon |
| **Doors** | East wall | Open/close North and South sliding doors |
| **Trap** | South wall | **TRIGGER** fires spike trap (after arming delay); **Arm Delay** cycles 0 / 0.5 / 1 / 2 s |
| **Camera** | North wall | Cycles security-monitor camera; monitor shows a SubViewport of the dungeon |

Dungeon sits **below** the control room. A large **glass floor** lets you watch heroes/doors/lights/spikes live. Dummy heroes A/B walk a fixed patrol ring (server-authoritative).

## Latency notes

- Every panel action is an RPC to the **host**, which applies dungeon state and replicates to all peers.
- Acting client timestamps the send; host ACKs; client shows **last action RTT** (input → server apply → ACK).
- Host local actions report `0 ms (host, local)`.
- Separate **ping to host** updates ~1 Hz for each player in the player list.
- Over the internet, expect tens–hundreds of ms of RTT. Note whether that still feels OK for "open the door *now*" coordination.

Tunables (exported on scripts): `hero_speed`, `trap_duration`, `door_slide_speed`, `hero_broadcast_hz`, `move_speed`, `sync_hz`, default port `24565` in `Net`.

## Suggested 15-minute playtest (4 people)

1. **0–2 min — Connect.** Host on one machine; others join via IP. Confirm names float above capsules and everyone can walk.
2. **2–5 min — Explore silently.** Each person stands at a different panel. Flip lights, open a door, fire the trap once. Confirm everyone sees the glass-floor + monitor consequences. Glance at RTT/ping on the HUD.
3. **5–12 min — Live ops (the real test).** Goal: keep both heroes looping without getting stuck behind closed doors *and* without walking into spikes. Host does **not** assign roles. Listen for unprompted talk across panels.
4. **12–15 min — Debrief.** Did anyone coordinate without being asked? Did anyone sit silently at "their" panel the whole time? Was the glass view enough awareness? Was RTT a problem?

Voice: Discord (or similar). No in-game voice.

## Internet play (first real 4-player test)

1. Host opens UDP port **24565** (or chosen port) on router/firewall to the host PC.
2. Host runs `godot --path .` → HOST.
3. Others JOIN with the host's public IP + port.
4. If connect fails: check firewall, try LAN first, or use a VPN (ZeroTier/Tailscale) and join the VPN IP.
5. Watch **last action RTT** during the trap/door moments — that's the latency answer for this spike.

## Project layout

```
project.godot
README.md
run_smoke_test.sh
scenes/main.tscn
scripts/
  main.gd        # menu + CLI (--server / --client / --autotest)
  net.gd         # ENet, player registry, ping, RTT helper (autoload)
  world.gd       # control room + panels + glass + monitor
  dungeon.gd     # dungeon state, doors/lights/trap/heroes
  player.gd      # FP capsule + interact raycast
  hud.gd         # player list, RTT, prompt
  graybox.gd     # mesh helpers
  autotest.gd    # headless smoke driver
```
