extends Node

# ============================================================================
# W13 · A2 存活型口径测量（整幕连续跑，只测不改值）
# 运行：
#   Godot --headless --fixed-fps 60 --path <项目> res://tools/w13_survival_probe.tscn -- \
#       --out=res://docs/_evidence/w13_2026-12-08 [--seeds=2001,...] [--act=1|2|3] [--speed=20]
#
# 口径（与 W12 尺子 B 对齐，只把「god HP 单房」换成「真实 HP 连续整幕」）：
#   · 每幕按真实 ROOMS 房序列顺序推进；宝箱/事件房跳过（不产生战斗压力），
#     营地按「休整」结算（+25% 最大 HP，走 _linear_camp_rest 真实现）。
#   · 玩家 HP 真实（BALANCE.player_hp_base；本探针不拾取成长/奖励，故整幕恒为 100）。
#   · 尺子 B 构筑：ACT1 B1 / ACT2 B2 / ACT3 B3（2 武器 + 1–2 技能 + 护符 + 2 消耗品）。
#   · bot 与 W12 尺子 B 相同：完美停轮 + HP<40% 喝治疗 + 干扰时净化 + 低血优先防御符号。
#   · HP 跨房连续；死亡（LOST）即终止本幕剩余房。
#   · 每房开局用派生种子重钉全局随机流（房间间奖励/演出不参与本探针），
#     保证同种子跨进程可复现；连续性由 HP/消耗品状态承担，不依赖 RNG 历史。
#
# 输出：<out>/survival_results.json
#   rows[] 每房一行：act/kind/name/duty/ria/idx/seed/turns/terminal/hp_start/hp_end/
#                     hp_max/damage_taken/heal_total/dead
#   acts[] 每幕每种子一行：act/seed/end_hp/end_ratio/dead/heal_total/rooms
# 判定三指标由 tools/w13_report.py 汇总（本探针只产原始读数）。
# ============================================================================

const SEEDS_DEFAULT := [2001, 2002, 2003, 2004, 2005, 2006, 2007, 2008, 2009, 2010,
	2011, 2012, 2013, 2014, 2015, 2016, 2017, 2018, 2019, 2020]
const OUT_DEFAULT := "res://docs/_evidence/w13_2026-12-08"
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

# 真实房位（与 W12 尺子 B 相同）
const RIA_NORMAL := {"base": 0, "build": 1, "operation": 3}
const RIA_ELITE := {"output": 2, "operation": 4}
const RIA_BOSS := 5

var OUT := OUT_DEFAULT
var SEEDS: Array = SEEDS_DEFAULT
var ONLY_ACT := 0
var TIME_SCALE := TIME_SCALE_DEFAULT

var duel: DuelController
var rows: Array = []
var acts: Array = []
var _t0 := 0


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			OUT = arg.substr(6)
		elif arg.begins_with("--seeds="):
			SEEDS = _parse_ints(arg.substr(8))
		elif arg.begins_with("--act="):
			ONLY_ACT = int(arg.substr(6))
		elif arg.begins_with("--turncap="):
			TURN_CAP_LOCAL = int(arg.substr(10))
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
	await _run_all()
	_write_outputs()
	_print_summary()
	print("W13SURV|DONE|rows=%d|acts=%d|elapsed=%dms" % [
		rows.size(), acts.size(), Time.get_ticks_msec() - _t0])
	SaveSystem.reset_lobby_data()
	get_tree().quit(0)


func _run_all() -> void:
	var act_list: Array[int] = [1, 2, 3]
	if ONLY_ACT > 0:
		act_list = [ONLY_ACT]
	for seed_v in SEEDS:
		for a in act_list:
			var res: Dictionary = await _run_act(int(seed_v), int(a))
			rows.append_array(res["rooms"])
			acts.append(res["summary"])
			var sm: Dictionary = res["summary"]
			print("W13SURV|ACT|seed=%d|act=%d|end_hp=%d/%d|ratio=%.3f|dead=%s|heal=%d|rooms=%d" % [
				int(seed_v), int(a), int(sm["end_hp"]), int(sm["hp_max"]),
				float(sm["end_ratio"]), str(bool(sm["dead"])), int(sm["heal_total"]),
				int(sm["rooms"])])


func _run_act(seed_v: int, act: int) -> Dictionary:
	var ruler: Dictionary = RULER_B.get(str(clampi(act, 1, 3)), RULER_B["1"])
	_apply_ruler(ruler)
	seed(seed_v)
	duel.forced_run_seed = seed_v
	# 与 W12 尺子同一初始化入口：full_reset 建 ROOMS / 重置局内状态 / 真实 HP=base。
	duel._confirm_loadout()
	await get_tree().process_frame
	# 真实 HP：整幕从满开始（不拾取成长/奖励）。
	duel.player_hp_max = int(duel.BALANCE.player_hp_base)
	duel.player_hp = duel.player_hp_max
	duel.readability.apply_preset("readable")

	var room_idx: Array[int] = []
	for i in duel.ROOMS.size():
		var r: RoomData = duel.ROOMS[i]
		if int(r.act) != act:
			continue
		room_idx.append(i)

	var out_rooms: Array = []
	var dead := false
	var heal_total := 0
	var killed_at := -1
	for pos in room_idx.size():
		var idx: int = room_idx[pos]
		var room: RoomData = duel.ROOMS[idx]
		var kind := String(room.kind)
		if kind == "chest" or kind == "event":
			continue   # 非战斗特殊房：不驱动 UI，也不产生战斗压力
		if kind == "camp":
			var hp0: int = int(duel.player_hp)
			var max0: int = int(duel.player_hp_max)
			var h0: int = int(duel._telemetry.heal_total)
			duel.in_interroom = false
			duel._start_linear_camp(idx)
			await get_tree().process_frame
			duel._linear_camp_rest()
			await get_tree().process_frame
			var gained: int = int(duel._telemetry.heal_total) - h0
			heal_total += gained
			out_rooms.append({
				"name": String(room.name), "act": act, "kind": "camp", "duty": "",
				"ria": -1, "idx": idx, "seed": seed_v, "turns": 0, "terminal": "CAMP",
				"hp_start": hp0, "hp_end": int(duel.player_hp), "hp_max": max0,
				"damage_taken": 0, "heal_total": gained, "dead": false,
			})
			duel.in_interroom = false
			continue
		if kind != "normal" and kind != "elite" and kind != "boss":
			continue

		var hp0: int = int(duel.player_hp)
		var max0: int = int(duel.player_hp_max)
		var d0: int = int(duel._telemetry.damage_taken)
		var h0: int = int(duel._telemetry.heal_total)
		# 每房重钉随机流：房间间的商店/演出不参与本探针，重钉保证跨进程可复现。
		seed(int((seed_v * 131 + idx * 977 + act * 7919) & 0x7fffffff))
		duel.in_interroom = false
		var ria := _ria_for(room)
		duel.start_room_data(room, idx, ria, false)
		duel.game_state = DuelController.FlowState.PLAYING
		duel._busy = false
		duel.readability.apply_preset("readable")
		await get_tree().process_frame

		var loop := 0
		while loop < TURN_CAP_LOCAL:
			loop += 1
			if duel.game_state != DuelController.FlowState.PLAYING:
				break
			_auto_consume()
			var err: String = await _play_turn()
			if err != "OK":
				break

		var terminal := "CAP"
		if duel.peaceful_win:
			terminal = "WON_PEACE"
		elif duel.game_state == DuelController.FlowState.WON or int(duel.enemy_hp) <= 0:
			terminal = "WON"
		elif duel.game_state == DuelController.FlowState.LOST:
			terminal = "LOST"
		var dmg: int = int(duel._telemetry.damage_taken) - d0
		var heal: int = int(duel._telemetry.heal_total) - h0
		heal_total += heal
		var hp_end: int = maxi(0, int(duel.player_hp))
		var row_dead := terminal == "LOST"
		if row_dead:
			hp_end = 0
		out_rooms.append({
			"name": String(room.name), "act": act, "kind": kind,
			"duty": String(room.duty), "ria": ria, "idx": idx, "seed": seed_v,
			"turns": int(duel.turn_count), "terminal": terminal,
			"hp_start": hp0, "hp_end": hp_end, "hp_max": max0,
			"damage_taken": dmg, "heal_total": heal, "dead": row_dead,
		})
		if row_dead:
			dead = true
			killed_at = idx
			# 死亡后本幕剩余战斗房补占位行：口径分母固定，指标 B 的窗口不因早死而缺样本。
			for rest in range(pos + 1, room_idx.size()):
				var ridx: int = room_idx[rest]
				var rr: RoomData = duel.ROOMS[ridx]
				var rk := String(rr.kind)
				if rk != "normal" and rk != "elite" and rk != "boss":
					continue
				out_rooms.append({
					"name": String(rr.name), "act": act, "kind": rk,
					"duty": String(rr.duty), "ria": _ria_for(rr), "idx": ridx, "seed": seed_v,
					"turns": 0, "terminal": "SKIP_DEAD",
					"hp_start": 0, "hp_end": 0, "hp_max": max0,
					"damage_taken": 0, "heal_total": 0, "dead": true,
				})
			break

	var end_hp := 0 if dead else int(duel.player_hp)
	var hp_max := int(duel.player_hp_max)
	var summary := {
		"act": act, "seed": seed_v, "dead": dead, "killed_at_idx": killed_at,
		"end_hp": end_hp, "hp_max": hp_max,
		"end_ratio": (float(end_hp) / float(hp_max)) if hp_max > 0 else 0.0,
		"heal_total": heal_total, "rooms": out_rooms.size(),
	}
	return {"rooms": out_rooms, "summary": summary}


func _ria_for(room: RoomData) -> int:
	var kind := String(room.kind)
	var duty := String(room.duty)
	if kind == "normal":
		return int(RIA_NORMAL.get(duty, 0))
	if kind == "elite":
		return int(RIA_ELITE.get(duty, 2))
	if kind == "boss":
		return RIA_BOSS
	return 0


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


func _write_outputs() -> void:
	var meta := {
		"generated_by": "tools/w13_survival_probe.gd",
		"seeds": SEEDS,
		"only_act": ONLY_ACT,
		"time_scale": TIME_SCALE,
		"turn_cap": TURN_CAP_LOCAL,
		"ruler_b": RULER_B,
		"ria_normal": RIA_NORMAL,
		"ria_elite": RIA_ELITE,
		"ria_boss": RIA_BOSS,
		"rows": rows,
		"acts": acts,
	}
	var f := FileAccess.open(OUT + "/survival_results.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(meta, "  "))


func _print_summary() -> void:
	for a in [1, 2, 3]:
		var ss: Array = []
		for s in acts:
			if int(s["act"]) == a:
				ss.append(s)
		if ss.is_empty():
			continue
		var dead := 0
		var end_ok := 0
		var ratios: Array = []
		for s in ss:
			if bool(s["dead"]):
				dead += 1
			else:
				ratios.append(float(s["end_ratio"]))
				if float(s["end_ratio"]) >= 0.6:
					end_ok += 1
		var med := _median(ratios)
		print("W13SURV|SUM|act=%d|n=%d|dead=%d|end_ge60=%d|end_ratio_med=%.3f" % [
			a, ss.size(), dead, end_ok, med])


func _median(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	var n := b.size()
	if n % 2 == 1:
		return float(b[n / 2])
	return (float(b[n / 2 - 1]) + float(b[n / 2])) / 2.0


func _parse_ints(text: String) -> Array:
	var out: Array = []
	for part in text.split(",", false):
		out.append(int(part.strip_edges()))
	return out
