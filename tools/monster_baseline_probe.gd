extends Node

# ============================================================================
# 全怪物体系 · 阶段 0 · 真实 HP 基线探针（双口径同场记录，只测不改）
# 运行：
#   Godot --headless --fixed-fps 60 --path . res://tools/monster_baseline_probe.tscn -- \
#       [--out=res://docs/_evidence/monster_stage0_2026-12-13/raw] \
#       [--manifest=res://docs/_evidence/monster_stage0_2026-12-13/manifest.json] \
#       [--build=s3|s4|initial|burst|defense|floor] [--act=1|2|3] [--seeds=...]
#
# 口径：
#   · 真实玩家 HP（BALANCE.player_hp_base，当前 110），不作弊、不锁血、不自动回血；
#   · 同一场同时记录旧口径 damage_taken / damage_blocked / heal_total 与新口径
#     entry_hp / exit_hp / net_hp_loss（= entry - exit，负值表示净恢复），字段不混用；
#   · 每个怪物按「实际可出现的节点 × 当前中档 ria」逐档测量；主口径 S3/S4 各 20 种子，
#     其余四类各 10 种子（预注册，不因结果增删）；
#   · 只读 manifest 的 61 配置；不改任何怪物/玩家侧数值。
# ============================================================================

const MANIFEST_DEFAULT := "res://docs/_evidence/monster_stage0_2026-12-13/manifest.json"
const OUT_DEFAULT := "res://docs/_evidence/monster_stage0_2026-12-13/raw"
const TURN_CAP := 120
const HEAL_PCT := 0.40
const TIME_SCALE := 20.0

const SEEDS_MAIN: Array[int] = [2001, 2002, 2003, 2004, 2005, 2006, 2007, 2008, 2009, 2010,
	2011, 2012, 2013, 2014, 2015, 2016, 2017, 2018, 2019, 2020]
const SEEDS_AUX: Array[int] = [3001, 3002, 3003, 3004, 3005, 3006, 3007, 3008, 3009, 3010]

# 六类冻结构筑（2026-12-13 阶段 0 预注册）。完整成长 = growth/mastery 开启 +
# 确定性幕间锻魂（ACT2/ACT3 各 +8 符号伤害）+ 该幕标准技能/护符/消耗品支撑；
# 随机技艺不伪造，保持可复现。S3/S4 只差武器对，其余支撑按幕一致。
const ACT_SUPPORT := {
	1: {"skills": ["guard"], "charms": [], "consumables": ["heal_potion", "purify_potion"]},
	2: {"skills": ["guard", "aegis"], "charms": ["guard_charm"],
		"consumables": ["heal_potion", "purify_potion"]},
	3: {"skills": ["guard", "aegis"], "charms": ["guard_charm", "sharp_charm"],
		"consumables": ["heal_potion", "greater_heal_potion"]},
}
const BUILDS := {
	"s3": {"growth": true, "mastery": true, "boons": true, "act_support": true,
		"weapons": ["fire_sword", "ice_staff"], "skills": [],
		"charms": [], "consumables": []},
	"s4": {"growth": true, "mastery": true, "boons": true, "act_support": true,
		"weapons": ["fire_sword", "flame_staff"], "skills": [],
		"charms": [], "consumables": []},
	"initial": {"growth": false, "mastery": false, "boons": false,
		"weapons": ["iron_sword", "fire_sword"], "skills": ["guard"],
		"charms": [], "consumables": ["heal_potion", "purify_potion"]},
	"burst": {"growth": true, "mastery": true, "boons": true,
		"weapons": ["fire_sword", "flame_staff"], "skills": ["meteor_judgment", "ember_spark"],
		"charms": ["rage_charm", "sharp_charm"], "consumables": ["heal_potion", "purify_potion"]},
	"defense": {"growth": true, "mastery": true, "boons": true,
		"weapons": ["iron_sword", "fire_sword"], "skills": ["aegis", "guard"],
		"charms": ["guard_charm", "regen_charm"], "consumables": ["heal_potion", "greater_heal_potion"]},
	"floor": {"growth": false, "mastery": false, "boons": false,
		"weapons": ["iron_sword", "fire_sword"], "skills": [],
		"charms": [], "consumables": []},
}

var OUT := OUT_DEFAULT
var MANIFEST := MANIFEST_DEFAULT
var BUILD := "s3"
var GOD := false
var ONLY_ACT := 0
var ONLY_CONFIGS: Array = []
var SEEDS_OVERRIDE: Array = []

var duel: DuelController
var manifest: Dictionary = {}
var rows: Array = []
var _fails := 0
var _t0 := 0


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			OUT = arg.substr(6)
		elif arg.begins_with("--manifest="):
			MANIFEST = arg.substr(11)
		elif arg.begins_with("--build="):
			BUILD = arg.substr(8)
		elif arg.begins_with("--act="):
			ONLY_ACT = int(arg.substr(6))
		elif arg.begins_with("--god="):
			GOD = int(arg.substr(6)) != 0
		elif arg.begins_with("--seeds="):
			SEEDS_OVERRIDE = _parse_ints(arg.substr(8))
		elif arg.begins_with("--config="):
			ONLY_CONFIGS = Array(String(arg.substr(9)).split(",", false))
	Engine.time_scale = TIME_SCALE
	if not BUILDS.has(BUILD):
		print("MATRIX|FAIL|unknown_build|%s" % BUILD)
		get_tree().quit(1)
		return
	var mtext := FileAccess.get_file_as_string(MANIFEST)
	manifest = JSON.parse_string(mtext) if mtext != "" else {}
	if not (manifest is Dictionary) or (manifest.get("rows", []) as Array).size() != 61:
		print("MATRIX|FAIL|manifest_61|%s" % MANIFEST)
		get_tree().quit(1)
		return
	await _spawn_duel()
	await _measure_all()
	_write_output()
	var ok := _fails == 0 and not rows.is_empty()
	print("MATRIX|RESULT %s (build=%s act=%s rows=%d fails=%d elapsed=%dms) out=%s" % [
		"PASS" if ok else "FAIL", BUILD, "all" if ONLY_ACT <= 0 else str(ONLY_ACT),
		rows.size(), _fails, Time.get_ticks_msec() - _t0, OUT])
	SaveSystem.reset_lobby_data()
	get_tree().quit(0 if ok else 1)


# 阶段 7 探针隔离：每个 config 从干净 run 状态起跑。
# 销毁上一配置的 DuelController、清空大厅存档并重新实例化，避免上一配置的战斗遗留
# （大厅/图鉴/生涯/元进度、槽位上限 maxi 累积、挂起节点与内部计数等）改变本配置的
# 初始化随机流消耗或房间状态；同一配置内多节点/多场仍按原口径连续测量（与单配置单独跑一致）。
func _spawn_duel() -> void:
	if duel != null:
		duel.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		duel = null
	SaveSystem.reset_lobby_data()
	duel = load("res://scenes/duel/duel.tscn").instantiate() as DuelController
	duel.demo_config.enabled = false
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame


func _measure_all() -> void:
	var seeds: Array = _seeds_for_build()
	var per_config := {}
	var measured_configs := 0
	for r in manifest.get("rows", []):
		if not (r is Dictionary):
			continue
		var act := int(r.get("act", 0))
		if ONLY_ACT > 0 and act != ONLY_ACT:
			continue
		if not ONLY_CONFIGS.is_empty() and not ONLY_CONFIGS.has(String(r.get("config_id", ""))):
			continue
		if measured_configs > 0:
			await _spawn_duel()
		measured_configs += 1
		var room: RoomData = load(String(r.get("room_path", "")))
		if room == null:
			_fails += 1
			print("MATRIX|FAIL|room_load|%s" % r.get("config_id", ""))
			continue
		var before := rows.size()
		for slot in r.get("nodes", []):
			var ria := int(slot.get("ria", -1))
			var node := int(slot.get("node", -1))
			if ria < 0:
				_fails += 1
				continue
			for seed_v in seeds:
				var row: Dictionary = await _fight(room, r, node, ria, int(seed_v))
				rows.append(row)
		per_config[String(r.get("config_id", ""))] = rows.size() - before
		print("MATRIX|CONFIG|%s|%s|act%d|%s|duty=%s|rows=%d" % [
			String(r.get("config_id", "")), String(r.get("name", "")), act,
			String(r.get("kind", "")), String(r.get("duty", "")), rows.size() - before])


func _seeds_for_build() -> Array:
	if not SEEDS_OVERRIDE.is_empty():
		return SEEDS_OVERRIDE
	return SEEDS_MAIN if (BUILD == "s3" or BUILD == "s4") else SEEDS_AUX


func _fight(room: RoomData, manifest_row: Dictionary, node: int, ria: int, seed_v: int) -> Dictionary:
	_apply_build(int(room.act))
	seed(seed_v)
	duel.forced_run_seed = seed_v
	duel._confirm_loadout()
	await get_tree().process_frame
	_apply_post_confirm(int(room.act))
	duel.ROOMS.clear()
	duel.ROOMS.append(room)
	duel.start_room_data(room, 0, ria, false)
	duel.game_state = DuelController.FlowState.PLAYING
	duel._busy = false
	duel.in_interroom = false   # 探针直连单房：绕过节点幕间门禁（不改生产状态机）
	if GOD:
		# 旧口径对照：只抬高玩家 HP 保证能读到击杀回合；承伤仍按真实数值记录。
		duel.player_hp_max = 1000000
		duel.player_hp = 1000000
	duel.readability.apply_preset("readable")
	await get_tree().process_frame
	var hp_max := maxi(1, int(duel.player_hp_max))
	var entry_hp := int(duel.player_hp)
	var enemy_hp_max := int(duel.enemy_hp_max)
	var enemy_atk := int(duel.enemy_atk)
	var intent_seq: Array = []
	var loops := 0
	while loops < TURN_CAP:
		loops += 1
		if duel.game_state != DuelController.FlowState.PLAYING:
			break
		_auto_consume()
		var err := await _play_turn()
		if err != "OK":
			_fails += 1
			break
		var li: Dictionary = duel.last_enemy_intent
		if not li.is_empty():
			intent_seq.append(String(li.get("type", "none")))
	var tele: Dictionary = duel._telemetry.summary()
	var terminal := "CAP"
	if bool(duel.peaceful_win):
		terminal = "WON_PEACE"
	elif duel.game_state == DuelController.FlowState.WON or int(duel.enemy_hp) <= 0:
		terminal = "WON"
	elif duel.game_state == DuelController.FlowState.LOST or int(duel.player_hp) <= 0:
		terminal = "LOST"
	var exit_hp := int(duel.player_hp)
	var action_counts := {}
	for t in intent_seq:
		action_counts[t] = int(action_counts.get(t, 0)) + 1
	var trait_done := false
	var gimmick := "none"
	var phases := {}
	if duel.current_gimmick != null:
		if duel.current_gimmick.get("_done") != null:
			trait_done = bool(duel.current_gimmick.get("_done"))
		gimmick = String(duel.current_gimmick.get_script().resource_path).get_file().get_basename()
		for key in ["_phase2", "_phase3"]:
			var v = duel.current_gimmick.get(key)
			if v != null:
				phases[key] = bool(v)
	return {
		"build": BUILD,
		"caliber": "god" if GOD else "real",
		"seed": seed_v,
		"config_id": String(manifest_row.get("config_id", "")),
		"name": String(manifest_row.get("name", "")),
		"room_path": String(manifest_row.get("room_path", "")),
		"act": int(manifest_row.get("act", 0)),
		"kind": String(manifest_row.get("kind", "")),
		"final_boss": bool(manifest_row.get("final_boss", false)),
		"duty": String(manifest_row.get("duty", "")),
		"node": node,
		"ria": ria,
		"turns": int(duel.turn_count),
		"terminal": terminal,
		"player_hp_base": int(duel.BALANCE.player_hp_base),
		"entry_hp": entry_hp,
		"exit_hp": exit_hp,
		"net_hp_loss": entry_hp - exit_hp,
		"hp_max": hp_max,
		"damage_taken": int(tele.get("damage_taken", 0)),
		"damage_blocked": int(tele.get("damage_blocked", 0)),
		"heal_total": int(tele.get("heal_total", 0)),
		"enemy_hp_max": enemy_hp_max,
		"enemy_atk": enemy_atk,
		"intent_seq": intent_seq,
		"action_counts": action_counts,
		"gimmick": gimmick,
		"trait_done": trait_done,
		"phases": phases,
		"death_intent": String(duel.last_enemy_intent.get("type", "")) if terminal == "LOST" else "",
	}


# 每场开局前重设构筑；confirm 会 full_reset，所以锻魂必须在 confirm 之后补。
func _apply_build(room_act: int) -> void:
	var b: Dictionary = BUILDS[BUILD]
	duel.growth.enabled = bool(b["growth"])
	duel.mastery.enabled = bool(b["mastery"])
	var skills_src: Array = b["skills"]
	var charms_src: Array = b["charms"]
	var cons_src: Array = b["consumables"]
	if bool(b.get("act_support", false)):
		var sup: Dictionary = ACT_SUPPORT.get(clampi(room_act, 1, 3), ACT_SUPPORT[1])
		skills_src = sup["skills"]
		charms_src = sup["charms"]
		cons_src = sup["consumables"]
	var weapons: Array[String] = []
	for stem in b["weapons"]:
		weapons.append(_find_in(duel.WEAPON_POOL, String(stem)))
	duel.selected_loadout.assign(weapons)
	var skills: Array[String] = []
	for stem in skills_src:
		skills.append("res://resources/skills/%s.tres" % String(stem))
	duel.selected_skills.assign(skills)
	var charms: Array[String] = []
	for stem in charms_src:
		charms.append(_find_in(duel.ITEM_POOL, String(stem)))
	duel.selected_charms.assign(charms)
	var cons: Array[String] = []
	for stem in cons_src:
		cons.append("res://resources/consumables/%s.tres" % String(stem))
	duel.selected_consumables.assign(cons)


func _apply_post_confirm(room_act: int) -> void:
	var b: Dictionary = BUILDS[BUILD]
	duel.loadout_max = maxi(int(duel.loadout_max), (b["weapons"] as Array).size())
	duel.skill_max = maxi(1, (b["skills"] as Array).size())
	duel.charm_max = maxi(1, (b["charms"] as Array).size())
	if bool(b["boons"]):
		# 完整成长：按幕补确定性锻魂（ACT2 +8；ACT3 +16，与整局两次选择一致）。
		var act := room_act
		if act >= 2:
			duel.growth.grant_act_boon(2, "power")
		if act >= 3:
			duel.growth.grant_act_boon(3, "power")
	duel._apply_charms()


func _find_in(pool: Array, stem: String) -> String:
	for p in pool:
		if String(p).ends_with("/" + stem + ".tres"):
			return String(p)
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
				target = _turn_target()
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


func _write_output() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var name := "%s_%s_act%s.json" % [BUILD, "god" if GOD else "real",
		"all" if ONLY_ACT <= 0 else str(ONLY_ACT)]
	var data := {
		"generated_by": "tools/monster_baseline_probe.gd",
		"build": BUILD,
		"caliber": "god" if GOD else "real",
		"build_config": BUILDS[BUILD],
		"act_support": ACT_SUPPORT,
		"act": ONLY_ACT,
		"seeds": _seeds_for_build(),
		"player_hp_base": int(duel.BALANCE.player_hp_base),
		"rows": rows,
	}
	var f := FileAccess.open(OUT + "/" + name, FileAccess.WRITE)
	if f == null:
		_fails += 1
		print("MATRIX|FAIL|write|%s" % (OUT + "/" + name))
		return
	f.store_string(JSON.stringify(data, "  "))
	f.close()


func _parse_ints(text: String) -> Array:
	var out: Array = []
	for part in text.split(",", false):
		out.append(int(part.strip_edges()))
	return out
