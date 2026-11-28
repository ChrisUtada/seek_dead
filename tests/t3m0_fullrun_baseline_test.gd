extends "res://tests/smoke_root.gd"

# ============================================================================
# T3-M0 D 组（2026-11-28）：36 次完整跑局基线。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3m0_fullrun_baseline_test.tscn
#
# 复用 smoke_root.gd 的 L2 完整跑局驱动（_boot / _drive_run / _play_one_turn /
# _auto_consume / 房间推进 / 战利品流程），只参数化「构筑 + 种子」，不另写战斗逻辑。
# 6 构筑 × 6 种子 = 36 次，构筑与种子在 docs/_evidence 中先冻结再跑。
# 每房记录：planned 表现时长、回合数、直接伤害、承伤、结算耗时、结果；
# 加载与玩家输入等待在 headless 固定帧 bot 驱动下不计入（与 planned/结算分列）。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const MACE := "res://resources/weapon_templates/mace.tres"
const HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
const DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"
const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const SHADOW_DAGGER := "res://resources/weapon_templates/shadow_dagger.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const ICE_GUN := "res://resources/weapon_templates/ice_gun.tres"
const GLACIER_GREATSWORD := "res://resources/weapon_templates/glacier_greatsword.tres"

const RUN_DEADLINE_MS := 180000

# 预注册（跑前冻结）：6 构筑 × 6 种子。
const BUILDS := [
	{"id": "B1 火系协同", "weapons": [FIRE_SWORD, FLAME_STAFF]},
	{"id": "B2 火焰剑+防御", "weapons": [FIRE_SWORD, MACE]},
	{"id": "B3 高盾光", "weapons": [HOLY_SWORD, DAWN_BOW]},
	{"id": "B4 高盾暗", "weapons": [NIGHT_SCYTHE, SHADOW_DAGGER]},
	{"id": "B5 无盾", "weapons": [IRON_SWORD, BATTLE_AXE]},
	{"id": "B6 非火对照", "weapons": [ICE_GUN, GLACIER_GREATSWORD]},
]
const SEEDS := [20261211, 20261212, 20261213, 20261214, 20261215, 20261216]

var _run_t0 := 0
var _run_id := ""
var _run_seed := 0
var _run_rows: Array = []
var _cur: Dictionary = {}
var _run_turns := 0
var _run_dmg := 0
var _run_planned := 0.0
var _run_shield := 0.0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	var duel: DuelController = await _boot()
	if duel == null:
		print("T3M0RUN|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	duel.demo_config.enabled = false

	# 固定参数顺序：构筑外层、种子内层，全部跑完，不替换/不补跑。
	# T3M0_SPLIT=0/1 仅用于把同一批 36 次分两次进程落日志（样本不变，仍按预注册顺序）。
	var split := OS.get_environment("T3M0_SPLIT")
	for bi in BUILDS.size():
		if split != "" and (bi % 2) != int(split):
			continue
		var b: Dictionary = BUILDS[bi]
		for s in SEEDS:
			await _run_once(duel, b, int(s))

	print("T3M0RUN|RESULT %s (runs=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", BUILDS.size() * SEEDS.size(), _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _run_once(duel: DuelController, b: Dictionary, s: int) -> void:
	_run_id = String(b["id"])
	_run_seed = s
	_run_rows.clear()
	_cur = {}
	_run_turns = 0
	_run_dmg = 0
	_run_planned = 0.0
	_run_shield = 0.0
	_run_t0 = Time.get_ticks_msec()

	seed(s)
	_setup_build(duel, b["weapons"] as Array)
	await get_tree().process_frame
	# 开局已进入首房；先建立首房行。
	_begin_room(duel)

	var res: Dictionary = await _drive_run(duel, false, false)
	var terminal := String(res.get("terminal", "NONE"))
	var final_outcome := "lost" if terminal == "LOST" else ("won" if terminal == "WON_GAME" else terminal.to_lower())
	_finalize_room(duel, final_outcome)
	var death_room := ""
	var death_enemy := ""
	if terminal == "LOST" and not _run_rows.is_empty():
		var last: Dictionary = _run_rows[_run_rows.size() - 1]
		death_room = str(int(last["idx"]) + 1)
		death_enemy = String(last["name"])

	print("T3M0RUN|%s|seed %d|%s|rooms_won %d/%d|turns %d|planned_run %.2fs|shield_run %.2fs|settle_run %.1fms|death %s%s" % [
		_run_id, s, terminal, int(res.get("rooms_won", 0)), int(res.get("rooms_total", 0)),
		_run_turns, _run_planned, _run_shield,
		float(duel.combat.presentation_snapshot()["settlement_ms_run"]),
		death_room if death_room != "" else "-",
		(" " + death_enemy) if death_enemy != "" else ""])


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


# 基类 _drive_run 每回合调用本方法；先处理换房，再打一回合，最后记一行。
func _play_one_turn(duel: DuelController) -> String:
	if _cur.is_empty() or int(_cur["idx"]) != int(duel.room_index):
		_finalize_room(duel, "won")
		_begin_room(duel)
	var r: String = await super._play_one_turn(duel)
	if r == "OK":
		_after_turn(duel)
	return r


func _begin_room(duel: DuelController) -> void:
	var snap: Dictionary = duel.combat.presentation_snapshot()
	_cur = {
		"idx": int(duel.room_index), "name": String(duel.enemy_name),
		"kind": String(duel.ROOMS[duel.room_index].kind) if duel.room_index < duel.ROOMS.size() else "",
		"turns": 0, "planned": 0.0, "shield": 0.0, "dmg": 0,
		"taken0": int(duel._telemetry.damage_taken),
		"settle0": float(snap["settlement_ms_run"]),
	}


func _after_turn(duel: DuelController) -> void:
	var snap: Dictionary = duel.combat.presentation_snapshot()
	var acc: Dictionary = duel.last_settlement_acc
	_cur["turns"] = int(_cur["turns"]) + 1
	_cur["planned"] = float(snap["planned_room"])
	_cur["shield"] = float(snap["shield_room"])
	_cur["dmg"] = int(_cur["dmg"]) + int(acc.get("dmg", 0))
	_cur["taken"] = int(duel._telemetry.damage_taken) - int(_cur["taken0"])
	_cur["settle_ms"] = float(snap["settlement_ms_run"]) - float(_cur["settle0"])
	_run_turns += 1
	_run_dmg += int(acc.get("dmg", 0))
	_run_planned = float(snap["planned_run"])
	_run_shield = float(snap["shield_run"])


func _finalize_room(duel: DuelController, outcome: String) -> void:
	if _cur.is_empty():
		return
	var row := _cur.duplicate()
	row["outcome"] = outcome
	_run_rows.append(row)
	print("T3M0ROOM|%s|seed %d|room %d %s|%s|turns %d|planned %.2fs|shield_plan %.2fs|dmg %d|taken %d|settle %.1fms|%s" % [
		_run_id, _run_seed, int(row["idx"]) + 1, String(row["kind"]), String(row["name"]),
		int(row["turns"]), float(row["planned"]), float(row["shield"]), int(row["dmg"]),
		int(row.get("taken", 0)), float(row.get("settle_ms", 0.0)), outcome])
	_cur = {}


# 逐回合驱动有独立看门狗；36 次跑局按每次重计时，避免一次超时污染后续样本。
func _deadline_hit() -> bool:
	return Time.get_ticks_msec() - _run_t0 > RUN_DEADLINE_MS


# 本套件只关心断言失败；关掉逐条 PASS 输出与 _report 堆积，保持日志可读。
func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		printerr("FAIL  ", label)


func _log(_line: String) -> void:
	pass
