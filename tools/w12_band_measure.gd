extends Node

# ============================================================================
# W12 阶段一 · 数值带宽测量（尺子 B 主判据 / 尺子 C 上限校验）
# 运行：
#   Godot --headless --fixed-fps 60 --path <项目> res://tools/w12_band_measure.tscn -- \
#       --out=res://docs/baseline/w12_band_2026-12-08 [--seeds=2001,...] [--only=normal,elite,boss]
#       [--monster=余烬傀儡] [--stem=a3_swarm_poison] [--act=1|2|3] [--ruler=1|2|3|C] [--speed=20] [--turncap=120]
#       [--riarule=old|flat|node --node=N]  # node=按幕×节点中档表；0=最终 Boss
#
# 口径：
#   · 真实房间资源 + start_room_data 真实回合链路；每怪 N 场、固定种子集、单进程串行。
#   · 尺子 B（主判据）：ACT1 = 2 武器 + 1 技能 + 0 护符 + 2 消耗品；
#     ACT2 = 同前 + 1 护符；ACT3 = 2 武器 + 2 技能 + 1 护符 + 2 消耗品 + 签名武器（fire_sword/holy_sword）。
#   · 尺子 C（只做一次上限校验）：满槽位（2 武器 + 2 技能 + 3 护符 + 4 消耗品），
#     武器取两把签名武器（签名效果随武器生效）；用于标记 <2 回合的过松项。
#   · 不修改任何 HP/ATK/护甲；god 只用于「跑完流程」的对照，本工具默认不抬玩家 HP。
#   · bot：完美停轮（读目标符号，等同 full_run_probe 的 perfect 档）+ 40% 自动喝药 + 干扰时净化；
#     这是一个「会玩但非最优」的确定性夹具，不是真人目押读数。
# ============================================================================

const SEEDS_DEFAULT := [2001, 2002, 2003, 2004, 2005, 2006, 2007, 2008, 2009, 2010,
	2011, 2012, 2013, 2014, 2015, 2016, 2017, 2018, 2019, 2020]
const OUT_DEFAULT := "res://docs/baseline/w12_band_2026-12-08"
const TURN_CAP := 120
const HEAL_PCT := 0.4
const TIME_SCALE_DEFAULT := 20.0

var TURN_CAP_LOCAL := TURN_CAP

const RULER_B := {
	"1": {"id": "B1", "weapons": ["iron_sword", "fire_sword"], "skills": ["guard"],
		"charms": [], "consumables": ["heal_potion", "purify_potion"]},
	"2": {"id": "B2", "weapons": ["iron_sword", "fire_sword"], "skills": ["guard"],
		"charms": ["guard_charm"], "consumables": ["heal_potion", "purify_potion"]},
	"3": {"id": "B3", "weapons": ["fire_sword", "holy_sword"], "skills": ["holy_verdict", "aegis"],
		"charms": ["sharp_charm"], "consumables": ["heal_potion", "purify_potion"]},
}
const RULER_C := {"id": "C", "weapons": ["fire_sword", "holy_sword"],
	"skills": ["holy_verdict", "meteor_judgment"],
	"charms": ["sharp_charm", "rage_charm", "element_charm"],
	"consumables": ["heal_potion", "greater_heal_potion", "purify_potion", "holy_burst"]}

# 真实房位（battle-in-act 序号 ria，0 起；用于 ante 幕内爬升）：
#   run_act_layout = normal, normal, special, elite, normal, elite, camp, boss
#   → 普通位 ria 0(base) / 1(build) / 3(operation)；精英位 ria 2(output) / 4(operation)；BOSS ria 5。
# 不按 ria=0 裸测，否则幕内 1.08 爬升被抹平，中后段读数偏松。
const RIA_NORMAL := {"base": 0, "build": 1, "operation": 3}
const RIA_ELITE := {"output": 2, "operation": 4}
const RIA_BOSS := 5

var OUT := OUT_DEFAULT
var RIA_RULE := "old"   # old = 旧斜率（按 duty 房位）；flat = 节点模式平档；node = 按幕×节点中档表
var NODE_NO := 0        # --riarule=node 时使用的节点号（1..9；0 = 最终 Boss）
var APPEND := false     # 分幕/分类分段跑：把新行并到已有 results.json
var SEEDS: Array = SEEDS_DEFAULT
var ONLY: Array = []
var ONLY_MONSTER := ""
var ONLY_STEM := ""
var ONLY_ACT := 0
var FORCE_RULER := ""
var TIME_SCALE := TIME_SCALE_DEFAULT
var DEBUG_TURNS := false

var duel: DuelController
var rows: Array = []
var _t0 := 0


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			OUT = arg.substr(6)
		elif arg.begins_with("--seeds="):
			SEEDS = _parse_ints(arg.substr(8))
		elif arg.begins_with("--only="):
			ONLY = arg.substr(7).split(",", false)
		elif arg.begins_with("--monster="):
			ONLY_MONSTER = arg.substr(10)
		elif arg.begins_with("--stem="):
			ONLY_STEM = arg.substr(7)
		elif arg.begins_with("--act="):
			ONLY_ACT = int(arg.substr(6))
		elif arg.begins_with("--ruler="):
			FORCE_RULER = arg.substr(8)
		elif arg.begins_with("--turncap="):
			TURN_CAP_LOCAL = int(arg.substr(10))
		elif arg.begins_with("--speed="):
			TIME_SCALE = float(arg.substr(8))
		elif arg.begins_with("--riarule="):
			RIA_RULE = arg.substr(10)
		elif arg.begins_with("--node="):
			NODE_NO = int(arg.substr(7))
		elif arg == "--append":
			APPEND = true
		elif arg == "--debug":
			DEBUG_TURNS = true
	Engine.time_scale = TIME_SCALE
	if DEBUG_TURNS:
		print("W12DBG|ARGS|out=%s|seeds=%s|stem=%s|act=%d|ruler=%s|speed=%.1f|turncap=%d" % [
			OUT, str(SEEDS), ONLY_STEM, ONLY_ACT, FORCE_RULER, TIME_SCALE, TURN_CAP_LOCAL])
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	SaveSystem.reset_lobby_data()
	duel = load("res://scenes/duel/duel.tscn").instantiate() as DuelController
	duel.demo_config.enabled = false
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	await _measure_all()
	_write_outputs()
	print("W12BAND|DONE|runs=%d|elapsed=%dms" % [rows.size(), Time.get_ticks_msec() - _t0])
	SaveSystem.reset_lobby_data()
	get_tree().quit(0)


func _measure_all() -> void:
	for room in duel.ALL_ROOMS:
		var kind := String(room.kind)
		if kind != "normal" and kind != "elite" and kind != "boss":
			continue
		if not ONLY.is_empty() and not ONLY.has(kind):
			continue
		if ONLY_MONSTER != "" and String(room.name) != ONLY_MONSTER:
			continue
		if ONLY_STEM != "" and String(room.resource_path).get_file().get_basename() != ONLY_STEM:
			continue
		if ONLY_ACT > 0 and int(room.act) != ONLY_ACT:
			continue
		var ruler := _ruler_for(room)
		var ria := _ria_for(room)
		for seed_v in SEEDS:
			var row: Dictionary = await _fight(room, int(seed_v), ruler, ria)
			rows.append(row)
			print("W12BAND|%s|%s|act%d|%s|seed%d|ria=%d|turns=%d|%s|dmg=%d|hp=%.3f|intents=%s" % [
				String(room.name), kind, int(room.act), String(ruler["id"]), int(seed_v), ria,
				int(row["turns"]), String(row["terminal"]), int(row["damage_taken"]),
				float(row["hp_ratio"]), str(row["intent_hist"])])


func _ria_for(room: RoomData) -> int:
	var kind := String(room.kind)
	# 2026-12-13 中档爬坡：node = 按幕×节点表取值（--node=N；0=最终 Boss）。
	if RIA_RULE == "node":
		if bool(room.final_boss):
			return DuelController.NODE_RIA_FINAL
		var act: int = clampi(int(room.act), 1, 3)
		var row: Dictionary = DuelController.NODE_RIA_TABLE.get(act, {})
		return int(row.get(NODE_NO, 0))
	# B3（2026-12-11）复核口径：flat = 节点模式平档（普通 2 / 精英 4 / Boss 5 / 最终 6）。
	# W12BAND 的固定参考值不随 2026-12-13 中档表改动：最终仍按 6 记录单场基线。
	if RIA_RULE == "flat":
		if bool(room.final_boss):
			return 6
		match kind:
			"normal":
				return DuelController.NODE_RIA_NORMAL
			"elite":
				return DuelController.NODE_RIA_ELITE
			"boss":
				return DuelController.NODE_RIA_BOSS
		return 0
	var duty := String(room.duty)
	if kind == "normal":
		return int(RIA_NORMAL.get(duty, 0))
	if kind == "elite":
		return int(RIA_ELITE.get(duty, 2))
	if kind == "boss":
		return RIA_BOSS
	return 0


func _ruler_for(room: RoomData) -> Dictionary:
	if FORCE_RULER == "C":
		return RULER_C
	if FORCE_RULER != "":
		return RULER_B.get(FORCE_RULER, RULER_B["1"])
	if String(room.kind) == "boss" and FORCE_RULER == "":
		# Boss 归幕：ACT3 常规 BOSS 与最终 BOSS 用 ACT3 尺子；ACT1/ACT2 用对应幕。
		pass
	var act_key := str(clampi(int(room.act), 1, 3))
	return RULER_B.get(act_key, RULER_B["1"])


func _fight(room: RoomData, seed_v: int, ruler: Dictionary, ria: int = 0) -> Dictionary:
	_apply_ruler(ruler)
	seed(seed_v)
	duel.forced_run_seed = seed_v
	duel._confirm_loadout()
	await get_tree().process_frame
	duel.ROOMS.clear()
	duel.ROOMS.append(room)
	duel.start_room_data(room, 0, ria, false)
	duel.game_state = DuelController.FlowState.PLAYING
	duel._busy = false
	# 测量护栏：god HP 只防「打不到带内就死」中断读数；承伤按真实数值记录，
	# 「剩余 HP 比例」按 100 基础 HP 折算（见 README/回报口径）。不改敌人数值。
	duel.player_hp_max = 1000000
	duel.player_hp = 1000000
	duel.readability.apply_preset("readable")
	await get_tree().process_frame

	var hp_max: int = maxi(1, int(duel.player_hp_max))
	var intent_hist := {}
	var window_hist := {}
	var loop := 0
	while loop < TURN_CAP_LOCAL:
		loop += 1
		if duel.game_state != DuelController.FlowState.PLAYING:
			break
		if duel.current_gimmick != null:
			var w := String(duel.current_gimmick.rhythm_window(duel))
			if w != "":
				window_hist[w] = int(window_hist.get(w, 0)) + 1
		_auto_consume()
		var err := await _play_turn()
		if DEBUG_TURNS:
			print("W12DBG|%s|seed%d|loop=%d|turn=%d|ehp=%d/%d|err=%s|intent=%s" % [
				String(room.name), seed_v, loop, int(duel.turn_count), int(duel.enemy_hp),
				int(duel.enemy_hp_max), err, str(duel.last_enemy_intent.get("type", ""))])
		if err != "OK":
			break
		var li: Dictionary = duel.last_enemy_intent
		if not li.is_empty():
			var it := String(li.get("type", "none"))
			intent_hist[it] = int(intent_hist.get(it, 0)) + 1

	var tele: Dictionary = duel._telemetry.summary()
	var terminal := "CAP"
	if duel.peaceful_win:
		terminal = "WON_PEACE"
	elif duel.game_state == DuelController.FlowState.WON or int(duel.enemy_hp) <= 0:
		terminal = "WON"
	elif duel.game_state == DuelController.FlowState.LOST:
		terminal = "LOST"
	var trait_done := false
	if duel.current_gimmick != null and duel.current_gimmick.get("_done") != null:
		trait_done = bool(duel.current_gimmick.get("_done"))
	var gimmick := ""
	if duel.current_gimmick != null:
		gimmick = String(duel.current_gimmick.get_script().resource_path).get_file().get_basename()
	var phases := {}
	if duel.current_gimmick != null:
		for key in ["_phase2", "_phase3"]:
			var v = duel.current_gimmick.get(key)
			if v != null:
				phases[key] = bool(v)
	return {
		"monster": String(room.name),
		"kind": String(room.kind),
		"act": int(room.act),
		"duty": String(room.duty),
		"ria": ria,
		"path": String(room.resource_path),
		"ruler": String(ruler["id"]),
		"seed": seed_v,
		"turns": int(duel.turn_count),
		"terminal": terminal,
		"damage_taken": int(tele.get("damage_taken", 0)),
		"hp_ratio": clampf(1.0 - float(tele.get("damage_taken", 0)) / 100.0, -9.99, 1.0),
		"heal_total": int(tele.get("heal_total", 0)),
		"enemy_hp_max": int(duel.enemy_hp_max),
		"enemy_armor_max": int(duel.enemy_armor_max),
		"gimmick": gimmick,
		"trait_done": trait_done,
		"phases": phases,
		"intent_hist": intent_hist,
		"window_hist": window_hist,
	}


func _apply_ruler(ruler: Dictionary) -> void:
	var weapons: Array[String] = []
	for stem in ruler["weapons"]:
		weapons.append(_find_weapon(stem))
	duel.selected_loadout.assign(weapons)
	var skills: Array[String] = []
	for stem in ruler["skills"]:
		skills.append("res://resources/skills/%s.tres" % String(stem))
	duel.selected_skills.assign(skills)
	var consumables: Array[String] = []
	for stem in ruler["consumables"]:
		consumables.append("res://resources/consumables/%s.tres" % String(stem))
	duel.selected_consumables.assign(consumables)
	var charms: Array[String] = []
	for stem in ruler["charms"]:
		charms.append(_find_charm(stem))
	duel.selected_charms.assign(charms)
	duel.skill_max = maxi(1, ruler["skills"].size())
	duel.charm_max = maxi(1, ruler["charms"].size())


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


func _auto_consume() -> void:
	if duel.player_hp < int(duel.player_hp_max * HEAL_PCT):
		_use_effect("heal")
	if duel.pending_jam_reel >= 0 or duel.pending_lock_reel >= 0 or duel.pending_chaos or duel.pending_auto_stop:
		_use_effect("purify")


func _use_effect(effect: String) -> bool:
	for item in duel.consumable_slots:
		var data: Resource = load(String(item["path"]))
		if data != null and String(data.effect) == effect:
			duel.consumable_system.use(String(item["uid"]))
			return true
	return false


func _play_turn() -> String:
	duel._on_spin_pressed()
	var frames := 0
	var target := ""
	while frames < 900:
		frames += 1
		if duel.reel_system.spinning:
			if target == "":
				target = _turn_target()   # 条带在 spin 开始后才可读
			var r: int = -1
			if duel.debuffs != null and duel.debuffs.entangle_active():
				r = duel.debuffs.entangle_next(duel.reel_system)
			else:
				r = _next_reel()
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


# 夹具策略：默认打 Build 目标符号；HP < 35% 且轮上有护盾/治疗符号时优先自保。
func _turn_target() -> String:
	if duel.player_hp < int(duel.player_hp_max * 0.35):
		var def_path := _find_def_symbol()
		if def_path != "":
			return def_path
	return String(duel.readability.target_symbol_path)


func _find_def_symbol() -> String:
	for r in range(duel.reel_system.reel_strips.size()):
		var strip: Array = duel.reel_system.reel_strips[r]
		for cell in strip:
			if cell.is_empty():
				continue
			var sym = cell[0]
			if sym == null:
				continue
			var k := String(sym.kind)
			if k == "shield" or k == "heal":
				return String(sym.resource_path)
	return ""


func _next_reel() -> int:
	for r in range(duel.reel_system.reel_stopped.size()):
		if not duel.reel_system.reel_stopped[r] and not duel.reel_system.has_pending_stop(r):
			return r
	return -1


func _write_outputs() -> void:
	var merged: Array = rows
	if APPEND:
		var prev := FileAccess.get_file_as_string(OUT + "/results.json")
		if prev != "":
			var pd = JSON.parse_string(prev)
			if pd is Dictionary and (pd as Dictionary).get("rows", null) is Array:
				var all: Array = (pd as Dictionary)["rows"].duplicate()
				all.append_array(rows)
				merged = all
	var meta := {
		"generated_by": "tools/w12_band_measure.gd",
		"seeds": SEEDS,
		"only": ONLY,
		"forced_ruler": FORCE_RULER,
		"time_scale": TIME_SCALE,
		"ruler_b": RULER_B,
		"ruler_c": RULER_C,
		"ria_rule": RIA_RULE,
		"ria_normal": RIA_NORMAL,
		"ria_elite": RIA_ELITE,
		"ria_boss": RIA_BOSS,
		"rows": merged,
	}
	var f := FileAccess.open(OUT + "/results.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(meta, "  "))


func _parse_ints(text: String) -> Array:
	var out: Array = []
	for part in text.split(",", false):
		out.append(int(part.strip_edges()))
	return out
