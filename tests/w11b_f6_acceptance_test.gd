extends Node

# ============================================================================
# W11b F6（2026-12-08）· 收口验收：全路径 / 构筑三连可达性 / 固定种子读数
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/w11b_f6_acceptance_test.tscn
# 输出：F6A|RESULT PASS/FAIL (checks=.. fails=..) + F6A|D|.. / F6A|C|.. / F6A|B3|.. 读数行
#
# 覆盖（F6 工单 B/C/D）：
#   D：3 局固定 forced_run_seed 完整流程（25 房），逐局记录 P1/P2/P3 进入回合、
#      P3 尝试/三连次数、投影实际发牌分布、预告=生效一致率、胜负与 HP。
#   C：3 种代表构筑（输出/防御/治疗）在真实 P3 对局中各 5 个固定种子尝试，
#      记录达成回合数、成功率、失败原因；每种构筑固定种子至少一次真实和解，
#      同种子复跑读数一致（可复现）。
#   B3：① P1/P2 正常推进（D 组读数）；② P3 有效三连/三路和解通关（C 组）；
#       ③ P3 长期不三连/不触发和解——战斗继续、血锁不破、不误解和、玩家不受击。
#
# 阶段 6（2026-12-20）：P3 放下武器（非攻击 peace 意图），三路和解=三连/治疗符号/恢复净化消耗品。
# 纪律：只读产品行为 + 复用既有 bot 操作入口；不改随机袋/投影池/P3 判定/血锁/数值。
# ============================================================================

const ShadowG = preload("res://scripts/battle/gimmicks/shadow_projection_gimmick.gd")
const TripleRule = preload("res://scripts/battle/triple_rule.gd")

const GOD_HP := 1000000
const TURN_BUDGET := 400
const P3_TURN_LIMIT := 10
const RUN_SEEDS := [11, 22, 33]
const ATTEMPT_SEEDS := [101, 102, 103, 104, 105]

const BUILD_DAMAGE := {
	"name": "输出向",
	"weapons": ["fire_sword", "holy_sword"],
	"skills": ["holy_verdict", "meteor_judgment", "radiant_lance"],
}
const BUILD_DEFENSE := {
	"name": "防御向",
	"weapons": ["mace", "holy_sword"],
	"skills": ["aegis", "guard", "sanctuary"],
}
const BUILD_HEAL := {
	"name": "治疗向",
	"weapons": ["fire_sword", "holy_sword"],
	"skills": ["mend", "prayer", "renewal"],
}
const BUILDS := [BUILD_DAMAGE, BUILD_DEFENSE, BUILD_HEAL]

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_duel = await _boot()
	if _duel == null:
		print("F6A|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	# —— B3-③：P3 长期不三连 ——
	if OS.get_cmdline_user_args().has("--b3only"):
		await _path_p3_no_triple()
		print("F6A|RESULT %s (checks=%d fails=%d)"
			% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
		get_tree().quit(1 if _fails > 0 else 0)
		return

	# —— D：固定种子完整流程 ×3 ——
	var distributions := {"P1": {}, "P2": {}}
	var d_ok := true
	for seed_v in RUN_SEEDS:
		var st: Dictionary = await _full_run(BUILD_DAMAGE, int(seed_v))
		d_ok = d_ok and _check_d_run(st)
		_merge_dist(distributions, st)
	_d_check_distribution(distributions)

	# —— C：三种构筑的 P3 真实对局 ——
	var c_stats := {}
	for b in BUILDS:
		c_stats[String(b["name"])] = await _build_attempts(b)

	# —— B3-③：P3 长期不三连 ——
	await _path_p3_no_triple()

	print("---")
	print("F6A|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# 整局（D 组）
# ---------------------------------------------------------------------------
func _full_run(build: Dictionary, seed_v: int) -> Dictionary:
	_apply_build(_duel, build)
	_duel.forced_run_seed = seed_v
	seed(seed_v)
	_duel._confirm_loadout()
	await get_tree().process_frame
	_god_hp(_duel)
	var bal: Resource = DuelController.BALANCE
	var orig: float = float(bal.get("player_dmg_mult"))
	bal.set("player_dmg_mult", orig * 3.0)

	var st := {
		"seed": seed_v, "terminal": "NONE", "rooms_won": 0,
		"p1_turn": -1, "p2_turn": -1, "p3_turn": -1,
		"p3_spins": 0, "p3_triples": 0, "p3_win": false,
		"hp_p3": -1, "hp_end": -1, "dmg_p3": 0,
		"preview_ok": 0, "preview_bad": 0,
		"applied_p1": {}, "applied_p2": {},
	}
	var run_start := Time.get_ticks_msec()
	var last_room := -999
	var room_turns := 0
	var just_won := false
	var last_hp := int(_duel.player_hp)

	while Time.get_ticks_msec() - run_start < 240000:
		if _duel.game_state == DuelController.FlowState.LOST:
			st["terminal"] = "LOST@%d" % (_duel.room_index + 1)
			_duel._on_overlay_button_pressed()
			await get_tree().process_frame
			break
		if _duel.game_state == DuelController.FlowState.WON:
			if not just_won:
				st["rooms_won"] = _duel.room_index + 1
				if _duel.room_flow.post_battle_active and _duel.room_flow.post_battle_has_growth():
					_duel.room_flow.auto_pick_post_battle(["growth"])
				else:
					_duel._on_reward_skip_pressed()
				await get_tree().process_frame
				if _duel.in_interroom:
					just_won = true
				elif _duel._is_run_final(_duel.room_index):
					st["terminal"] = "WON_GAME"
					break
				else:
					st["terminal"] = "BROKEN"
					break
			else:
				just_won = false
				_duel._on_next_room_pressed()
				await get_tree().process_frame
				if _duel._chapter_intro != null and _duel._chapter_intro.visible:
					_duel._chapter_intro.auto_continue("power")
					await get_tree().process_frame
				_god_hp(_duel)
			continue
		if _duel.in_interroom:
			continue
		if _duel.room_index != last_room:
			last_room = _duel.room_index
			room_turns = 0
			last_hp = int(_duel.player_hp)
		room_turns += 1
		if room_turns > TURN_BUDGET:
			st["terminal"] = "STUCK@%d" % (_duel.room_index + 1)
			break

		var final_room: bool = _in_final_room(_duel)
		var g = _duel.current_gimmick
		var pre_pending := ""
		var pre_applied := 0
		var pre_p2 := false
		var pre_hp := 0
		if final_room and g != null:
			if int(st["p1_turn"]) < 0:
				st["p1_turn"] = int(_duel.turn_count)
			pre_pending = String(g.pending_name())
			pre_applied = int(g.applied_count())
			pre_p2 = bool(g.get("_phase2"))
			pre_hp = int(_duel.player_hp)

		var t: String = await _play_one_turn(_duel)
		if t != "OK":
			st["terminal"] = t
			break

		if final_room and g != null:
			if bool(g.get("_phase2")) and int(st["p2_turn"]) < 0:
				st["p2_turn"] = int(_duel.turn_count)
			if bool(g.get("_phase3")):
				if int(st["p3_turn"]) < 0:
					st["p3_turn"] = int(_duel.turn_count)
					st["hp_p3"] = int(_duel.player_hp)
				st["p3_spins"] = int(st["p3_spins"]) + 1
				if TripleRule.is_valid_triple(_duel.grid, _duel.grid_elem):
					st["p3_triples"] = int(st["p3_triples"]) + 1
				if _duel.peaceful_win:
					st["p3_win"] = true
				if pre_hp > int(_duel.player_hp):
					st["dmg_p3"] = int(st["dmg_p3"]) + (pre_hp - int(_duel.player_hp))
			if int(g.applied_count()) > pre_applied:
				var nm := String(g.last_projection_name())
				var bucket := "P2" if pre_p2 else "P1"
				var d: Dictionary = st["applied_p1"] if bucket == "P1" else st["applied_p2"]
				d[nm] = int(d.get(nm, 0)) + 1
				if pre_pending != "":
					if nm == pre_pending:
						st["preview_ok"] = int(st["preview_ok"]) + 1
					else:
						st["preview_bad"] = int(st["preview_bad"]) + 1

		if _duel.game_state == DuelController.FlowState.PLAYING and _duel.player_hp < last_hp:
			last_hp = int(_duel.player_hp)
		last_hp = int(_duel.player_hp)
		if _duel.player_hp < GOD_HP / 2:
			_duel.player_hp = GOD_HP

	if String(st["terminal"]) == "NONE":
		st["terminal"] = "DEADLINE"
	st["hp_end"] = int(_duel.player_hp)
	bal.set("player_dmg_mult", orig)
	print("F6A|D|seed=%d|terminal=%s|rooms=%d|p1@%d|p2@%d|p3@%d|p3spins=%d|triples=%d|win=%s|hp_p3=%d|dmg_p3=%d|hp_end=%d|preview=%d/%d|p1dist=%s|p2dist=%s" % [
		seed_v, String(st["terminal"]), int(st["rooms_won"]),
		int(st["p1_turn"]), int(st["p2_turn"]), int(st["p3_turn"]),
		int(st["p3_spins"]), int(st["p3_triples"]), "Y" if bool(st["p3_win"]) else "N",
		int(st["hp_p3"]), int(st["dmg_p3"]), int(st["hp_end"]),
		int(st["preview_ok"]), int(st["preview_ok"]) + int(st["preview_bad"]),
		str(st["applied_p1"]), str(st["applied_p2"]),
	])
	return st


func _check_d_run(st: Dictionary) -> bool:
	var seed_v := int(st["seed"])
	var tag := "D seed%d" % seed_v
	_check(String(st["terminal"]) == "WON_GAME" and int(st["rooms_won"]) == 25,
		"%s 完整流程 25 房通关（%s / 胜%d）" % [tag, st["terminal"], st["rooms_won"]])
	_check(bool(st["p3_win"]), "%s P3 有效三连/三路和解通关" % tag)
	_check(int(st["dmg_p3"]) == 0, "%s 最终 BOSS P3 玩家未受击（dmg_p3=%d）" % [tag, int(st["dmg_p3"])])
	_check(int(st["p2_turn"]) > int(st["p1_turn"]) and int(st["p3_turn"]) >= int(st["p2_turn"]),
		"%s 阶段按 P1→P2→P3 推进（%d→%d→%d）" % [tag, st["p1_turn"], st["p2_turn"], st["p3_turn"]])
	_check(int(st["preview_bad"]) == 0 and int(st["preview_ok"]) > 0,
		"%s 预告=生效 100%%（%d/%d）" % [tag, st["preview_ok"],
			int(st["preview_ok"]) + int(st["preview_bad"])])
	var p1_ok := true
	for nm in st["applied_p1"]:
		if not ShadowG.PROJECTION_NAMES.slice(0, 8).has(String(nm)):
			p1_ok = false
	var p2_ok := true
	for nm in st["applied_p2"]:
		if not ShadowG.PROJECTION_NAMES.has(String(nm)):
			p2_ok = false
	_check(p1_ok and p2_ok, "%s 发牌只落在设计池（P1 8 项 / P2 10 项）" % tag)
	return String(st["terminal"]) == "WON_GAME" and bool(st["p3_win"])


func _merge_dist(dist: Dictionary, st: Dictionary) -> void:
	for nm in st["applied_p1"]:
		dist["P1"][nm] = int(dist["P1"].get(nm, 0)) + int(st["applied_p1"][nm])
	for nm in st["applied_p2"]:
		dist["P2"][nm] = int(dist["P2"].get(nm, 0)) + int(st["applied_p2"][nm])


func _d_check_distribution(dist: Dictionary) -> void:
	var missing_p1: Array[String] = []
	for i in 8:
		if not dist["P1"].has(ShadowG.PROJECTION_NAMES[i]):
			missing_p1.append(ShadowG.PROJECTION_NAMES[i])
	var missing_p2: Array[String] = []
	for i in range(8, 10):
		if not dist["P2"].has(ShadowG.PROJECTION_NAMES[i]):
			missing_p2.append(ShadowG.PROJECTION_NAMES[i])
	print("F6A|DIST|p1=%s|p2=%s|never_p1=%s|never_p2=%s" % [
		str(dist["P1"]), str(dist["P2"]), str(missing_p1), str(missing_p2)])
	# 分布是读数不是硬性覆盖要求：只断言始终有发牌、且不出现设计外名称。
	_check(_dict_sum(dist["P1"]) > 0, "D 投影分布 P1 有发牌（%d 次）" % _dict_sum(dist["P1"]))
	_check(_dict_sum(dist["P2"]) > 0, "D 投影分布 P2 有发牌（%d 次）" % _dict_sum(dist["P2"]))


# ---------------------------------------------------------------------------
# 构筑三连可达性（C 组）
# ---------------------------------------------------------------------------
func _build_attempts(build: Dictionary) -> Dictionary:
	var results: Array[Dictionary] = []
	for seed_v in ATTEMPT_SEEDS:
		var r: Dictionary = await _p3_attempt(build, int(seed_v))
		results.append(r)
	# 固定种子复跑：与首轮同种子读数一致（可复现）。
	var again: Dictionary = await _p3_attempt(build, int(ATTEMPT_SEEDS[0]))
	var first: Dictionary = results[0]
	var replay_ok: bool = bool(again["win"]) == bool(first["win"]) and int(again["spins"]) == int(first["spins"])
	var name := String(build["name"])
	var wins := 0
	var spins_sum := 0
	var reasons := {}
	for r in results:
		if bool(r["win"]):
			wins += 1
			spins_sum += int(r["spins"])
		else:
			var why := String(r.get("reason", "unknown"))
			reasons[why] = int(reasons.get(why, 0)) + 1
	var avg := 0.0 if wins == 0 else float(spins_sum) / float(wins)
	print("F6A|C|build=%s|attempts=%d|wins=%d|rate=%d%%|avg_spins=%.1f|reasons=%s|replay=%s|spins=%s" % [
		name, results.size(), wins, int(round(100.0 * float(wins) / float(results.size()))),
		avg, str(reasons), "OK" if replay_ok else "MISMATCH", str(_spin_list(results))])
	_check(wins >= 1, "C %s 构筑至少一次真实和解（%d/%d）" % [name, wins, results.size()])
	_check(replay_ok, "C %s 固定种子复跑读数一致（%s）" % [name, "OK" if replay_ok else "MISMATCH"])
	_check(wins == results.size() or reasons.size() > 0,
		"C %s 失败原因已记录（%s）" % [name, str(reasons)])
	return {"wins": wins, "attempts": results.size(), "replay": replay_ok}


func _p3_attempt(build: Dictionary, seed_v: int) -> Dictionary:
	var duel: DuelController = await _spawn_build(build, seed_v)
	var g = _enter_p3(duel)
	var out := {"win": false, "spins": 0, "reason": ""}
	var spins := 0
	while spins < P3_TURN_LIMIT and duel.game_state == DuelController.FlowState.PLAYING:
		spins += 1
		var res: String = await _spin_one(duel, true, spins)
		if res != "OK":
			out["reason"] = res
			break
		if duel.peaceful_win:
			out["win"] = true
			break
	out["spins"] = spins
	if not bool(out["win"]) and String(out["reason"]) == "":
		out["reason"] = "10 拍内未达成三连"
	duel.queue_free()
	await get_tree().process_frame
	return out


func _spin_list(results: Array[Dictionary]) -> Array:
	var out := []
	for r in results:
		out.append(int(r["spins"]))
	return out


# ---------------------------------------------------------------------------
# B3-③：P3 长期不三连
# ---------------------------------------------------------------------------
func _path_p3_no_triple() -> void:
	var duel: DuelController = await _spawn_build(BUILD_DAMAGE, 777)
	var g = _enter_p3(duel)
	var hp_entry: int = int(duel.enemy_hp)
	var hp_start: int = int(duel.player_hp)
	var spins := 0
	while spins < 12 and duel.game_state == DuelController.FlowState.PLAYING:
		spins += 1
		var res: String = await _spin_one(duel, false, spins)
		if res != "OK":
			break
	var intent_type := String(duel.enemy_intent.get("type", ""))
	print("F6A|B3|spins=%d|state=%d|peaceful=%s|hp=%d->%d|enemy_hp=%d|intent=%s" % [
		spins, int(duel.game_state), str(duel.peaceful_win),
		hp_start, int(duel.player_hp), int(duel.enemy_hp), intent_type])
	_check(duel.game_state == DuelController.FlowState.PLAYING,
		"B3 长期不三连：战斗继续（state=%d）" % int(duel.game_state))
	_check(not duel.peaceful_win, "B3 长期不三连：没有误解和")
	_check(int(duel.enemy_hp) == hp_entry and int(duel.enemy_hp) >= 1,
		"B3 长期不三连：失谐拍无伤害、血锁不破（%d→%d）" % [hp_entry, int(duel.enemy_hp)])
	_check(int(duel.turn_count) == spins
		and intent_type == "none" and bool(duel.enemy_intent.get("peace", false)),
		"B3 长期不和解：P3 敌人放下武器（intent=%s peace=%s，回合=%d）" % [
			intent_type, str(bool(duel.enemy_intent.get("peace", false))), int(duel.turn_count)])
	_check(int(duel.player_hp) == hp_start, "B3 长期不和解：P3 玩家不受击（HP %d→%d）" % [hp_start, int(duel.player_hp)])
	_check(int(duel.pending_jam_reel) == -1 and int(duel.pending_lock_reel) == -1
		and int(duel.pending_steal_reel) == -1 and int(duel.pending_confuse_reel) == -1
		and not bool(duel.pending_chaos) and not bool(duel.pending_auto_stop)
		and duel.frozen_cols.is_empty() and int(duel.player_frost) == 0,
		"B3 长期不和解：P3 无强控残留")
	duel.queue_free()
	await get_tree().process_frame


# ---------------------------------------------------------------------------
# 对局入口 / bot
# ---------------------------------------------------------------------------
func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _spawn_build(build: Dictionary, seed_v: int) -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_apply_build(duel, build)
	duel.forced_run_seed = seed_v
	seed(seed_v)
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _apply_build(duel: DuelController, build: Dictionary) -> void:
	# Sprint 6A 夹具：本测试驱动线性流程（in_interroom / _on_next_room_pressed），固定走线性模式；
	# 并预置 12 常规首领击败记录（零 RNG、全池抽取不变）使整局可达真·最终首领。
	duel.node_mode_override = false
	var fb_paths: Array[String] = duel.regular_boss_paths()
	var car: Dictionary = duel.meta["career"] if duel.meta.get("career", {}) is Dictionary else {}
	car["bosses"] = fb_paths.duplicate()
	duel.meta["career"] = car
	if duel._career != null:
		duel._career._bosses.assign(fb_paths)
	var weapons: Array[String] = []
	for w in build["weapons"]:
		weapons.append(_find_path(duel.WEAPON_POOL, String(w)))
	duel.selected_loadout.assign(weapons)
	var skills: Array[String] = []
	for s in build["skills"]:
		skills.append("res://resources/skills/%s.tres" % String(s))
	duel.selected_skills.assign(skills)
	duel.selected_consumables.assign([])
	duel.selected_charms.clear()


func _find_path(pool: Array[String], stem: String) -> String:
	for p in pool:
		if p.ends_with("/" + stem + ".tres"):
			return p
	return pool[0]


func _final_room(duel: DuelController) -> RoomData:
	for r in duel.ALL_ROOMS:
		if r.final_boss:
			return r
	return null


func _in_final_room(duel: DuelController) -> bool:
	return duel.room_index >= 0 and duel.room_index < duel.ROOMS.size() \
		and bool(duel.ROOMS[duel.room_index].final_boss)


# 直接进入真·最终 P3（真实房间、真实转轮；只把 HP 压到 P3 区间）。
func _enter_p3(duel: DuelController):
	var room := _final_room(duel)
	var saved: Script = room.gimmick_script
	room.gimmick_script = null
	duel.current_gimmick = null
	duel.ROOMS.clear()
	duel.ROOMS.append(room)
	duel.start_room_data(room, 0, 0, false)
	room.gimmick_script = saved
	var g = saved.new()
	duel.current_gimmick = g
	g.on_room_start(duel)
	duel.turn_count = 0
	duel.enemy_hp_max = 1000
	duel.enemy_hp = 120
	duel.enemy_armor = 0
	duel.enemy_armor_max = 0
	duel.enemy_element = "none"
	duel.enemy_status.clear()
	duel.enemy_status_pending.clear()
	duel.pending_jam_reel = -1
	duel.pending_lock_reel = -1
	duel.pending_steal_reel = -1
	duel.pending_chaos = false
	duel.pending_auto_stop = false
	duel.pending_confuse_reel = -1
	duel.confused_cols.clear()
	duel.frozen_cols.clear()
	duel.player_frost = 0
	duel.peaceful_win = false
	duel._busy = false
	duel.game_state = DuelController.FlowState.PLAYING
	duel.player_hp_max = GOD_HP
	duel.player_hp = GOD_HP
	duel.sync_phase_before_clamp()
	return g


func _spin_one(duel: DuelController, want_triple: bool, seq: int) -> String:
	duel._on_spin_pressed()
	var target = null
	var guard := 0
	while guard < 900:
		if duel.reel_system.spinning:
			if want_triple:
				if target == null:
					target = _p3_pick_target(duel)
				if target != null:
					_p3_lock_targets(duel, target, seq * 300)
			else:
				_lock_distinct(duel)
		elif not duel._busy and not _any_absorbing(duel):
			return "OK"
		guard += 1
		await get_tree().process_frame
	print("F6A|TURN_FRAME_GUARD|room=%d|seq=%d" % [duel.room_index + 1, seq])
	return "TURN_FRAME_GUARD"


func _play_one_turn(duel: DuelController) -> String:
	duel._on_spin_pressed()
	var target = null
	var p3_wait := 0
	var guard := 0
	while guard < 900:
		if duel.reel_system.spinning:
			if _p3_active(duel) and target == null:
				target = _p3_pick_target(duel)
			if target != null:
				p3_wait += 1
				_p3_lock_targets(duel, target, p3_wait)
			else:
				duel._on_spin_button_pressed()
		elif not duel._busy and not _any_absorbing(duel):
			return "OK"
		guard += 1
		await get_tree().process_frame
	return "TURN_FRAME_GUARD"


# 长期不三连：每列停在互不相同的符号上。
func _lock_distinct(duel: DuelController) -> void:
	var used := {}
	for r in DuelController.REELS:
		if r >= duel.reel_system.reel_stopped.size() or duel.reel_system.reel_stopped[r]:
			continue
		if duel.reel_system.is_absorbing(r) or duel.reel_system.has_pending_stop(r):
			continue
		if r >= duel.reel_system.reel_strips.size():
			continue
		var strip: Array = duel.reel_system.reel_strips[r]
		if strip.is_empty():
			continue
		var pick := 0
		for i in range(strip.size()):
			var cell = strip[i]
			var sym = cell[0] if cell is Array else cell
			var p := String(sym.resource_path) if sym != null else ""
			# 阶段 6：避开治疗符号，确保 B3 只验证「长期不达成任何和解条件」，不误解和。
			if p != "" and not used.has(p) and String(sym.kind) != "heal":
				pick = i
				used[p] = true
				break
		duel.reel_system.reel_cursor[r] = pick
		duel.reel_system.lock_reel(r, false, "forced")


func _p3_active(duel: DuelController) -> bool:
	var g = duel.current_gimmick
	if g == null:
		return false
	if not String(g.get_script().resource_path).ends_with("shadow_projection_gimmick.gd"):
		return false
	if g.get("_phase3") == null:
		return false
	return g.get("_phase3") == true


func _p3_pick_target(duel: DuelController):
	var rs = duel.reel_system
	if rs.reel_strips.is_empty():
		return null
	var strip: Array = rs.reel_strips[0]
	var tally := {}
	for cell in strip:
		var sym = cell[0] if cell is Array else cell
		if sym == null or String(sym.kind) in ["trash", "gold", "miss"]:
			continue
		var key := String(sym.resource_path) + "|" + String(cell[1]) if cell is Array else String(sym.resource_path)
		tally[key] = int(tally.get(key, 0)) + 1
	var best_key := ""
	var best_n := 0
	for k in tally:
		if int(tally[k]) > best_n:
			best_key = k
			best_n = int(tally[k])
	if best_key == "":
		return null
	for cell in strip:
		var sym = cell[0] if cell is Array else cell
		if sym == null:
			continue
		var key := String(sym.resource_path) + "|" + String(cell[1]) if cell is Array else String(sym.resource_path)
		if key == best_key:
			return [sym, String(cell[1]) if cell is Array else "none"]
	return null


func _p3_lock_targets(duel: DuelController, target, waited: int) -> void:
	var rs = duel.reel_system
	for r in DuelController.REELS:
		if r < 0 or r >= rs.reel_stopped.size() or rs.reel_stopped[r]:
			continue
		if r >= rs.reel_strips.size() or rs.reel_strips[r].is_empty():
			continue
		if rs.is_absorbing(r) or rs.has_pending_stop(r):
			continue
		var strip: Array = rs.reel_strips[r]
		var tpath: String = String(target[0].resource_path)
		var telem: String = String(target[1])
		var tidx: int = -1
		for i in range(strip.size()):
			var cell = strip[i]
			var sym = cell[0] if cell is Array else cell
			if sym != null and String(sym.resource_path) == tpath \
				and (not (cell is Array) or String(cell[1]) == telem):
				tidx = i
				break
		if tidx >= 0:
			rs.reel_cursor[r] = tidx
		elif waited <= 240:
			continue
		rs.lock_reel(r, false, "forced")


func _any_absorbing(duel: DuelController) -> bool:
	for r in DuelController.REELS:
		if duel.reel_system.is_absorbing(r):
			return true
	return false


func _god_hp(duel: DuelController) -> void:
	duel.player_hp_max = GOD_HP
	duel.player_hp = GOD_HP


func _dict_sum(d: Dictionary) -> int:
	var s := 0
	for k in d:
		s += int(d[k])
	return s


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
