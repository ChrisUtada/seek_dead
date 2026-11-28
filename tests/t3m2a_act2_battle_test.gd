extends "res://tests/smoke_root.gd"

# ============================================================================
# M2a 前置（2026-11-28）：ACT2 固定战斗场景基线（当前权重 HEAD）。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3m2a_act2_battle_test.tscn
#
# 目的：完整跑局只能到达 ACT1，ACT2 输出/生存改用「真实 ACT2 房间 + 固定入口快照 +
# 固定停轮输入 + 预注册种子」的单场战斗补测，供 M2a 4:4 试点对照。
# 不改任何战斗逻辑/数值；只复用 smoke_root 的真实回合驱动与 bot 策略。
# 场景、构筑、种子在 docs/_evidence/t3m2a0_paired_baseline_2026-11-28.md 中跑前冻结。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const MACE := "res://resources/weapon_templates/mace.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"

const ROOM_NORMAL := "res://resources/rooms/a2_brute_dark.tres"
const ROOM_ELITE := "res://resources/rooms/a2_elite_hexer_dark.tres"
const ROOM_BOSS := "res://resources/rooms/maze_whisperer.tres"

const ENTRY_HP := 100
const TURN_CAP := 80
const BATTLE_DEADLINE_MS := 90000

const BUILD_F1 := "F1 火系协同"
const BUILD_B2 := "B2 火焰剑+防御"
const BUILD_N1 := "N1 无火对照"

const BUILDS := [
	{"id": BUILD_F1, "weapons": [FIRE_SWORD, FLAME_STAFF]},
	{"id": BUILD_B2, "weapons": [FIRE_SWORD, MACE]},
	{"id": BUILD_N1, "weapons": [IRON_SWORD, BATTLE_AXE]},
]
const SEEDS := [20261211, 20261212, 20261213, 20261214, 20261215, 20261216]
const SCENES := [
	{"id": "N", "name": "普通", "room": ROOM_NORMAL},
	{"id": "E", "name": "精英", "room": ROOM_ELITE},
	{"id": "B", "name": "幕底Boss", "room": ROOM_BOSS},
]

var _battle_t0 := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	var duel: DuelController = await _boot()
	if duel == null:
		print("T3M2A2|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	duel.demo_config.enabled = false

	var battles := 0
	for sc in SCENES:
		for b in BUILDS:
			for s in SEEDS:
				await _fight(duel, sc, b, int(s))
				battles += 1

	print("T3M2A2|RESULT %s (battles=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", battles, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _fight(duel: DuelController, sc: Dictionary, b: Dictionary, s: int) -> void:
	# 每场重新配装并固定入口快照；种子在配装/开局 RNG 之后设置，只固定战斗随机流。
	_setup_build(duel, b["weapons"] as Array)
	var room: RoomData = load(String(sc["room"]))
	_check(room != null, "场景房间可加载 %s" % String(sc["room"]))
	if room == null:
		return
	duel.ROOMS.clear()
	duel.ROOMS.append(room)
	duel.shop_run_seed = maxi(1, s ^ 0x5A17)   # 无特殊房，仍钉住，保持与完整跑局同口径
	duel.player_hp_max = ENTRY_HP
	duel.player_hp = ENTRY_HP
	duel.player_shield = 0
	duel.gold = 0
	duel.charge_points = 0
	duel.player_status.clear()
	duel.player_buffs.clear()
	duel.damage_ledger.begin(0, 0)
	seed(s)
	duel.start_room_data(room, 0, 0, false)
	duel.combat.presentation_begin_run()
	_battle_t0 = Time.get_ticks_msec()
	var taken0 := int(duel._telemetry.damage_taken)

	var turns := 0
	var dmg := 0
	var shield_sum := 0.0
	var stuck := ""
	while turns < TURN_CAP:
		if duel.game_state != DuelController.FlowState.PLAYING:
			break
		_auto_consume(duel)
		var r: String = await _play_one_turn(duel)
		if r != "OK":
			stuck = r
			break
		turns += 1
		dmg += int(duel.last_settlement_acc.get("dmg", 0))
		shield_sum += float(duel.combat.presentation_snapshot()["shield_turn"])

	var result := "TIMEOUT"
	if duel.game_state == DuelController.FlowState.WON:
		result = "WIN"
	elif duel.game_state == DuelController.FlowState.LOST:
		result = "LOSE"
	var snap: Dictionary = duel.combat.presentation_snapshot()
	print("T3M2A2|%s|%s|%s|seed %d|%s|hp_left %d|turns %d|dmg %d|taken %d|shield_turn %.3f|planned %.2f%s" % [
		String(sc["id"]), String(b["id"]), String(room.name), s, result,
		int(maxi(0, duel.player_hp)), turns, dmg, int(duel._telemetry.damage_taken) - taken0,
		shield_sum / maxf(1.0, float(turns)), float(snap["planned_run"]),
		("|STUCK " + stuck) if stuck != "" else ""])
	_check(stuck == "", "%s %s seed %d 回合驱动正常" % [String(sc["id"]), String(b["id"]), s])
	_check(result != "TIMEOUT", "%s %s seed %d 在 %d 回合内结束（%s）" % [
		String(sc["id"]), String(b["id"]), s, TURN_CAP, result])
	_check(turns > 0 and float(snap["planned_run"]) > 0.0,
		"%s %s seed %d 产出有效回合与表现时长" % [String(sc["id"]), String(b["id"]), s])


func _setup_build(duel: DuelController, weapons: Array) -> void:
	duel.selected_loadout.clear()
	for w in weapons:
		duel.selected_loadout.append(String(w))
	var consumables: Array[String] = []
	for want in ["heal_potion", "purify_potion"]:
		for p in duel.ITEM_POOL:
			if p.ends_with(want + ".tres"):
				consumables.append(p)
				break
	duel.selected_consumables.assign(consumables.slice(0, 2))
	duel.selected_charms.clear()
	for want in ["guard_charm", "sharp_charm"]:
		for p in duel.ITEM_POOL:
			if p.ends_with(want + ".tres"):
				duel.selected_charms.append(p)
				break
	if duel.selected_charms.is_empty() and not duel.ITEM_POOL.is_empty():
		duel.selected_charms.append(duel.ITEM_POOL[0])
	duel.selected_skills.clear()
	for want in ["recovery", "magic_bolt"]:
		for p in duel.SKILL_POOL:
			if p.ends_with(want + ".tres"):
				duel.selected_skills.append(p)
				break
	if duel.selected_skills.is_empty() and not duel.SKILL_POOL.is_empty():
		duel.selected_skills.append(duel.SKILL_POOL[0])
	duel._confirm_loadout()


func _deadline_hit() -> bool:
	return Time.get_ticks_msec() - _battle_t0 > BATTLE_DEADLINE_MS


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		printerr("FAIL  ", label)


func _log(_line: String) -> void:
	pass
