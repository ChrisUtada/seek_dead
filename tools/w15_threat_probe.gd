extends Node

# ============================================================================
# W15 · B1 威胁读数探针（只测不改值）
# 运行：
#   Godot --headless --fixed-fps 60 --path . res://tools/w15_threat_probe.tscn -- \
#       --out=res://docs/_evidence/w15_2026-12-08 [--speed=20]
#
# 对 ACT3 每只普通怪：真实 start_room_data + 真实意图系统，跑 3 拍记录
# enemy_atk / 每拍已执行意图 / raw 直接伤害；再跑 2 拍记录玩家毒层与跳数。
# 不改数值、不改结算；玩家 HP 与敌人 HP 抬高只为避免提前结束。
# ============================================================================

const OUT_DEFAULT := "res://docs/_evidence/w15_2026-12-08"
const TIME_SCALE_DEFAULT := 20.0
const RULER_B3 := {"weapons": ["fire_sword", "holy_sword"],
	"skills": ["holy_verdict", "aegis"], "charms": ["sharp_charm"],
	"consumables": ["heal_potion", "purify_potion"]}
const RIA_NORMAL := {"base": 0, "build": 1, "operation": 3}

var OUT := OUT_DEFAULT
var TIME_SCALE := TIME_SCALE_DEFAULT
var duel: DuelController
var rows: Array = []


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			OUT = arg.substr(6)
		elif arg.begins_with("--speed="):
			TIME_SCALE = float(arg.substr(8))
	Engine.time_scale = TIME_SCALE
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	SaveSystem.reset_lobby_data()
	duel = load("res://scenes/duel/duel.tscn").instantiate() as DuelController
	duel.demo_config.enabled = false
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.hud.relic_ceremony_enabled = false
	await _run_all()
	_write_outputs()
	print("W15THREAT|DONE|rows=%d" % rows.size())
	SaveSystem.reset_lobby_data()
	get_tree().quit(0)


func _run_all() -> void:
	_apply_ruler()
	seed(2001)
	duel.forced_run_seed = 2001
	duel._confirm_loadout()
	await get_tree().process_frame
	var dir := DirAccess.open("res://resources/rooms")
	if dir == null:
		return
	var files: Array = []
	for f in dir.get_files():
		if String(f).ends_with(".tres"):
			files.append(String(f))
	files.sort()
	for f in files:
		var r: RoomData = load("res://resources/rooms/" + String(f))
		if r == null or int(r.act) != 3 or String(r.kind) != "normal":
			continue
		var row: Dictionary = await _measure_room(r, rows.size())
		rows.append(row)
		print("W15THREAT|ROOM|%s|atk=%d|raw3=%d|poison_after3=%d|ticks=%s|raw_types=%s" % [
			String(r.name), int(row["enemy_atk"]), int(row["raw3"]),
			int(row["poison_after_3"]), str(row["poison_ticks"]), str(row["beats"])])


func _measure_room(r: RoomData, idx: int) -> Dictionary:
	var ria := int(RIA_NORMAL.get(String(r.duty), 0))
	seed(2001 * 131 + idx * 977 + 3 * 7919)
	duel.in_interroom = false
	# turn_flow 读 ROOMS[room_index] 生成意图；临时让 ROOMS[0] 指向本房，确保循环/机制同源。
	var saved_rooms: Array = duel.ROOMS
	var one: Array[RoomData] = [r]
	duel.ROOMS = one
	duel.start_room_data(r, 0, ria, false)
	duel.game_state = DuelController.FlowState.PLAYING
	duel._busy = false
	duel.player_hp_max = 1000000
	duel.player_hp = 1000000
	duel.player_shield = 0
	duel.enemy_hp_max = 100000000
	duel.enemy_hp = 100000000
	duel.readability.apply_preset("readable")
	await get_tree().process_frame

	var beats: Array = []
	var poison_after_3 := 0
	var poison_after_4 := 0
	var poison_after_5 := 0
	var poison_base := 0
	var player_element := "none"
	for turn in range(5):
		var err: String = await _play_turn()
		if err != "OK":
			break
		var it: Dictionary = duel.last_enemy_intent.duplicate(true)
		var typ := String(it.get("type", ""))
		var val := int(it.get("value", 0))
		var direct := 0
		if typ == "double":
			direct = val * 2
		elif typ in ["attack", "heavy", "attune"]:
			direct = val   # attune 宣告拍同时造成一次直接攻击（_do_attune）
		if turn < 3:
			beats.append({"type": typ, "value": val, "direct": direct})
		var stacks := int(duel.player_status.get("poison", 0))
		if turn == 2:
			poison_after_3 = stacks
		elif turn == 3:
			poison_after_4 = stacks
		elif turn == 4:
			poison_after_5 = stacks
		if duel.current_gimmick != null:
			var pb = duel.current_gimmick.get("_poison_base")
			if pb != null:
				poison_base = int(pb)
	duel.ROOMS = saved_rooms
	var raw3 := 0
	for b in beats:
		raw3 += int((b as Dictionary).get("direct", 0))
	# 毒针：2 层毒在下一玩家回合跳 2 层、再下一回合跳 1 层（_tick_player_poison 每回合 -1）。
	var ticks: Array = []
	if poison_after_3 > 0:
		ticks.append({"turn": 4, "stacks": poison_after_3})
		if poison_after_3 > 1:
			ticks.append({"turn": 5, "stacks": poison_after_3 - 1})
	return {
		"name": String(r.name), "path": String(r.resource_path), "idx": idx,
		"duty": String(r.duty), "ria": ria, "hp": int(r.hp),
		"enemy_atk": int(duel.enemy_atk), "enemy_element": String(duel.enemy_element),
		"player_element": player_element,
		"beats": beats, "raw3": raw3,
		"poison_after_3": poison_after_3,
		"poison_after_4": poison_after_4,
		"poison_after_5": poison_after_5,
		"poison_base_gimmick": poison_base,
		"status_base_poison": float(duel.status_system.status_base("poison")),
		"poison_ticks": ticks,
		"intent_cycle": r.intent_cycle.duplicate(),
		"trait": String(r.gimmick_params.get("trait", "")),
	}


func _apply_ruler() -> void:
	var weapons: Array[String] = []
	for stem in RULER_B3["weapons"]:
		weapons.append(_find_weapon(stem))
	duel.selected_loadout.assign(weapons)
	var skills: Array[String] = []
	for stem in RULER_B3["skills"]:
		skills.append("res://resources/skills/%s.tres" % String(stem))
	duel.selected_skills.assign(skills)
	var consumables: Array[String] = []
	for stem in RULER_B3["consumables"]:
		consumables.append("res://resources/consumables/%s.tres" % String(stem))
	duel.selected_consumables.assign(consumables)
	var charms: Array[String] = []
	for stem in RULER_B3["charms"]:
		charms.append(_find_charm(stem))
	duel.selected_charms.assign(charms)
	duel.skill_max = 2
	duel.charm_max = 1


func _find_weapon(stem: String) -> String:
	for p in duel.WEAPON_POOL:
		if p.ends_with("/" + stem + ".tres"):
			return p
	return duel.WEAPON_POOL[0]


func _find_charm(stem: String) -> String:
	for p in duel.ITEM_POOL:
		if p.ends_with("/" + stem + ".tres"):
			return p
	return ""


func _play_turn() -> String:
	duel._on_spin_pressed()
	var frames := 0
	var target := ""
	while frames < 900:
		frames += 1
		if duel.reel_system.spinning:
			if target == "":
				target = String(duel.readability.target_symbol_path)
			var r: int = _next_reel()
			if r >= 0 and not duel.reel_system.reel_stopped[r] and not duel.reel_system.is_absorbing(r):
				var strip: Array = duel.reel_system.reel_strips[r]
				if not strip.is_empty():
					var idx := -1
					for i in strip.size():
						var sym = strip[i][0]
						if sym != null and String(sym.resource_path) == target:
							idx = i
							break
					duel.reel_system.reel_cursor[r] = (idx if idx >= 0 else 0)
					duel.reel_system.lock_reel(r, false, "player")
		elif not duel._busy:
			return "OK"
		await get_tree().process_frame
	return "TIMEOUT"


func _next_reel() -> int:
	for r in range(duel.reel_system.reel_stopped.size()):
		if not duel.reel_system.reel_stopped[r] and not duel.reel_system.has_pending_stop(r):
			return r
	return -1


func _write_outputs() -> void:
	var f := FileAccess.open(OUT + "/threat_results.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"generated_by": "tools/w15_threat_probe.gd",
			"seed": 2001,
			"rows": rows,
		}, "  "))
