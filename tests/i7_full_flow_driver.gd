extends Node

# ============================================================================
# I7 结构化通关驱动（仅测试侧，2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i7_full_flow_driver.tscn [--seed=N]
#
# C1 预注册策略（运行前固定，不得赛后调参；不读未来信息、不改数值、不跳房）：
#   · 奖励：按固定评分选当前合法项——低血(≤55%)治疗 10 分；克制当前敌人的武器 10 分、
#     普通武器 7 分；技能/符号/伤害/护盾 6 分；回路 6 分；金币 2 分；其余 3-4 分；同分取靠前。
#   · 精英对策武器：武器卡命中当前敌人弱点（克制倍率>1）即按上述 10 分优先选。
#   · 战斗：完美目押既有 readability 目标；HP<45% 用真实治疗消耗品；受干扰用净化消耗品。
#   · 商店：每步只买当前买得起且能立刻提升的一件（武器>技能>护符>消耗品）；
#     槽满时替换评分最低（攻击力最低）的已装备项；没有可买项就离开。
#   · 成长位：优先取真实成长（技艺/铭印）；没有则放弃。
# 复现口径（沿用 T3M0/M2a 预注册约定，仅测试侧）：
#   · seed(RUN_SEED) 固定战斗池随机流；shop_run_seed 钉为 RUN_SEED ^ 0x5A17 并按同式重建特殊房；
#   · 每房边界重播派生全局随机流（进房 / 奖励阶段各一次），消除演出侧 RNG 消耗的进程漂移。
# 约束：不改生产数值/权重/牌谱/种子/构筑顺序；不开无敌、不跳房、不改伤害。
# 记录：逐房 act/kind/name/HP/回合/BOSS 相位窗口，终局结算与完整 JSON 路径。
# ============================================================================

var RUN_SEED := 20261130
const TIME_SCALE := 40.0
const PIN_XOR := 0x5A17
const OUT_PATH := "user://i7_full_flow_path.json"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"

var duel: DuelController
var _path: Array = []
var _room_sequence: Array = []
var _last_seen := -999
var _result: Dictionary = {}
var _pending_replace_kind := ""   # ""=武器 / "circuit" / "skill"：当前替换弹层要选的目标类型
var _special_tags: Array = []


func _ready() -> void:
	# --seed=N：引擎前置参数与 `-- --seed=N` 用户参数都接受（此前只读 user_args 导致全部跑成默认种子）。
	var all_args: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	for arg in all_args:
		if arg.begins_with("--seed="):
			RUN_SEED = int(arg.substr(7))
	print("I7DRIVER|SEED|%d" % RUN_SEED)
	Engine.time_scale = TIME_SCALE
	seed(RUN_SEED)
	duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	duel.demo_config.enabled = false
	add_child(duel)
	await _wait(0.35)
	duel.readability.apply_preset("readable")
	duel._confirm_loadout()
	_pin_special_rooms()
	await _wait(0.15)
	_result["loadout"] = duel.selected_loadout.duplicate()
	_result["skills"] = duel.selected_skills.duplicate()
	_result["charms"] = duel.selected_charms.duplicate()
	_result["consumables"] = duel.selected_consumables.duplicate()
	await _drive()
	_result["path"] = _path
	_result["room_sequence"] = _room_sequence
	_result["seed"] = RUN_SEED
	_write_json(OUT_PATH, _result)
	print("I7DRIVER|RESULT|terminal=%s|act=%d|room=%d|rooms_total=%d|rooms_won=%d|turns=%d" % [
		String(_result.get("terminal", "")), int(_result.get("end_act", 0)),
		int(_result.get("end_room", 0)), int(_result.get("rooms_total", 0)),
		int(_result.get("rooms_won", 0)), int(_result.get("turns", 0))])
	print("I7DRIVER|SETTLE|gold=%d|hp=%d/%d|growth=%s|mastery=%s|relics=%d" % [
		int(_result.get("gold", 0)), int(_result.get("hp", 0)), int(_result.get("hp_max", 0)),
		String(_result.get("growth", "")), String(_result.get("mastery", "")),
		int(_result.get("relics", 0))])
	if String(_result.get("terminal", "")) == "LOST":
		print("I7DRIVER|DEATH|kind=%s|enemy=%s|act=%d|room=%d" % [
			String(_result.get("death_room_kind", "")), String(_result.get("death_enemy", "")),
			int(_result.get("death_act", 0)), int(_result.get("death_room", 0))])
	get_tree().quit(0 if String(_result.get("terminal", "")) == "WON_GAME" else 3)


func _drive() -> void:
	_result = {"terminal": "RUNNING", "rooms_won": 0, "rooms_total": duel.ROOMS.size(),
		"turns": 0, "gold": 0, "hp": 0, "hp_max": 0, "growth": "", "mastery": "", "relics": 0,
		"special_rooms": _special_tags}
	var frames := 0
	var current := {}
	var last_room := -999
	var won_seeded_room := -2
	while frames < 80000:
		frames += 1
		if duel.room_index >= 0 and duel.room_index != _last_seen:
			_last_seen = duel.room_index
			_room_sequence.append({
				"act": int(duel.current_act), "room": int(duel.room_index) + 1,
				"kind": String(duel.current_room.kind) if duel.current_room != null else "",
				"name": duel.enemy_name if duel.enemy_name != "" else (
					String(duel.current_room.name) if duel.current_room != null else ""),
			})
		if duel.hud._replace_dialog != null and duel.hud._replace_dialog.visible:
			_resolve_replace_dialog()
			await get_tree().process_frame
			continue
		if duel.hud.meta_screen.visible:
			_result["terminal"] = "WON_GAME"
			_end_room(current, true)
			break
		if duel.game_state == DuelController.FlowState.LOST:
			_result["terminal"] = "LOST"
			_record_death()
			_end_room(current)
			break
		if duel.in_interroom:
			seed(_room_seed(int(duel.room_index) + 1, 0))
			duel._on_next_room_pressed()
			await get_tree().process_frame
			if duel._chapter_intro != null and duel._chapter_intro.visible:
				duel._chapter_intro.continue_btn.pressed.emit()
			continue
		if duel.game_state == DuelController.FlowState.WON:
			_end_room(current, true)
			if duel.room_index != won_seeded_room:
				won_seeded_room = duel.room_index
				seed(_room_seed(int(duel.room_index), 1))
			if duel.room_flow.post_battle_active:
				_policy_post_battle()
			else:
				_policy_boss_reward()
			await get_tree().process_frame
			continue
		if duel.hud.shop_screen_is_open():
			_policy_shop_step()
			await get_tree().process_frame
			continue
		if duel.game_state == DuelController.FlowState.PLAYING and not duel.in_loadout:
			if duel.room_index != last_room:
				last_room = duel.room_index
				current = {
					"act": int(duel.current_act), "room": int(duel.room_index) + 1,
					"kind": String(duel.current_room.kind) if duel.current_room != null else "",
					"name": duel.enemy_name, "hp_start": int(duel.player_hp),
					"enemy_hp_start": int(duel.enemy_hp),
					"enemy_hp_max": int(duel.enemy_hp_max),
					"armor_start": int(duel.enemy_armor),
					"turns": 0, "phases": [], "hp_end": int(duel.player_hp),
					"enemy_hp_end": int(duel.enemy_hp), "finished": false,
				}
			_use_consumables()
			var err: String = await _play_turn(current)
			if err != "OK":
				_result["terminal"] = err
				_end_room(current)
				break
		else:
			await get_tree().process_frame
	if String(_result["terminal"]) == "RUNNING":
		_result["terminal"] = "FRAME_TIMEOUT"
	var telemetry: Dictionary = duel._telemetry.summary()
	_result["turns"] = int(telemetry.get("turns", 0))
	_result["gold"] = int(duel.gold)
	_result["hp"] = int(duel.player_hp)
	_result["hp_max"] = int(duel.player_hp_max)
	_result["growth"] = duel.growth.summary_line()
	_result["mastery"] = duel.mastery.summary_line()
	_result["relics"] = int(duel.run_relics.size())
	_result["end_act"] = int(duel.current_act)
	_result["end_room"] = int(duel.room_index) + 1


# 复现口径：把本局特殊房随机流钉到 RUN_SEED 派生值，并按同式（run_setup 的 seed ^ 0x5A17）重建
# 宝箱/事件房；房位/房数与战斗房池顺序不动。只改测试驱动，生产赋值与数值不碰。
func _pin_special_rooms() -> void:
	var want := maxi(1, RUN_SEED ^ PIN_XOR)
	duel.shop_run_seed = want
	var rng := RandomNumberGenerator.new()
	rng.seed = maxi(1, int(duel.shop_run_seed) ^ PIN_XOR)
	var used: Array = []
	var tags: Array[String] = []
	for i in duel.ROOMS.size():
		var old: RoomData = duel.ROOMS[i]
		if old.kind != "chest" and old.kind != "event":
			continue
		var sp: RoomData = duel.run_setup._make_special_room(int(old.act), rng, used)
		duel.ROOMS[i] = sp
		var eid := String(sp.gimmick_params.get("id", ""))
		if eid != "" and not used.has(eid):
			used.append(eid)
		tags.append("%d:%s:%s" % [int(old.act), String(sp.kind),
			String(sp.gimmick_params.get("item_path", eid))])
	_special_tags = tags
	print("I7DRIVER|PIN|shop_seed=%d|special=%s" % [want, ",".join(tags)])


func _room_seed(idx: int, phase: int) -> int:
	var v: int = RUN_SEED * 1103515245 + idx * 0x9E3779B1 + phase * 0x85EBCA77
	return absi(v % 2147483647) + 1


# 替换弹层：按预注册策略选“卸下哪个”——武器取攻击力最低，技能取 base_power 最低，回路取第一个。
func _resolve_replace_dialog() -> void:
	var target := ""
	if _pending_replace_kind == "circuit":
		target = String(duel.circuit_system.equipped[0]) if not duel.circuit_system.equipped.is_empty() else ""
	elif _pending_replace_kind == "skill":
		target = _weakest_skill()
	else:
		target = _weakest_weapon()
	_pending_replace_kind = ""
	if target == "":
		duel.hud._on_replace_cancelled()
	else:
		duel.hud._on_replace_chosen(target)


func _weakest_weapon() -> String:
	var best := ""
	var best_power := 1 << 30
	for p in duel.selected_loadout:
		var pw: int = int(duel.weapon_power(String(p)))
		if pw < best_power:
			best_power = pw
			best = String(p)
	return best


func _weakest_skill() -> String:
	var best := ""
	var best_power := 1e20
	for p in duel.selected_skills:
		var sd: SkillData = load(String(p))
		var pw: float = (float(sd.base_power) * float(sd.hit_rate)) if sd != null else 0.0
		if pw < best_power:
			best_power = pw
			best = String(p)
	return best


# C1 奖励策略：当前合法项按固定评分选最高；同分取靠前。返回索引，-1=无。
func _best_loot_index() -> int:
	var opts: Array = duel._reward_system.loot_offer_view().get("options", [])
	var best := -1
	var best_score := -1e9
	for i in range(opts.size()):
		var sc := _loot_score(opts[i] as Dictionary)
		if sc > best_score:
			best_score = sc
			best = i
	return best


func _loot_score(o: Dictionary) -> float:
	if bool(o.get("needs_replace", false)) and String(o.get("replace_kind", "")) == "skill":
		return 6.0
	var eid := String(o.get("effect_id", ""))
	var hp_ratio := float(duel.player_hp) / maxf(1.0, float(duel.player_hp_max))
	match eid:
		"heal":
			return 10.0 if hp_ratio <= 0.55 else 2.0
		"weapon_replace", "weapon_swap", "weapon_acquire":
			var wp := String((o.get("reel_impact", {}) as Dictionary).get("weapon_path", o.get("path", "")))
			var wd: WeaponData = load(wp) if wp != "" else null
			if wd != null and duel.current_room != null:
				return 10.0 if ElementCounter.multiplier(String(wd.element), String(duel.current_room.element)) > 1.0 else 7.0
			return 7.0
		"pick_perk", "run_power_bonus", "run_symbol_bonus", "mastery_gain", "symbol_effect_bonus", "circuit_acquire":
			return 6.0
		"shield_next_battle":
			return 6.0 if hp_ratio <= 0.7 else 4.0
		"pattern_bonus", "reel_control", "flame_affinity":
			return 4.0
		"gold_add":
			return 2.0
	return 3.0


func _policy_post_battle() -> void:
	var phase := String(duel.room_flow.post_battle_phase())
	if phase == "loot":
		var best := _best_loot_index()
		if best < 0:
			duel._on_reward_skip_pressed()
			return
		var opts: Array = duel._reward_system.loot_offer_view().get("options", [])
		var opt: Dictionary = opts[best]
		if bool(opt.get("needs_replace", false)):
			_pending_replace_kind = String(opt.get("replace_kind", "weapon"))
		duel._on_loot_offer_chosen(best)
		# 进入替换弹层时保留本次机会，等弹层选定后再结算；其余失败按放弃兜底。
		if duel.hud._replace_dialog != null and duel.hud._replace_dialog.visible:
			return
		if String(duel.room_flow.post_battle_phase()) == "loot":
			duel._on_reward_skip_pressed()
	elif phase == "growth":
		for cand in duel.room_flow.post_offer():
			if String((cand as Dictionary).get("slot", "")) != "growth":
				continue
			if String((cand as Dictionary).get("kind", "")) in ["perk", "imprint"]:
				duel._on_post_battle_growth_chosen(cand)
				return
		duel.room_flow.defer_growth()
	else:
		duel._on_reward_skip_pressed()


func _policy_boss_reward() -> void:
	var best := -1
	var best_score := -1e9
	for i in range(duel.reward_choices.size()):
		var c: Dictionary = duel.reward_choices[i]
		var sc := 0.0
		if String(c.get("kind", "")) == "boss_weapon":
			var wd: WeaponData = load(String(c.get("path", "")))
			sc = 10.0 if wd != null and duel.current_room != null \
				and ElementCounter.multiplier(String(wd.element), String(duel.current_room.element)) > 1.0 else 8.0
		elif String(c.get("kind", "")) == "boss_empty":
			sc = 1.0
		if sc > best_score:
			best_score = sc
			best = i
	if best < 0:
		duel._on_reward_skip_pressed()
		return
	var cand: Dictionary = duel.reward_choices[best]
	if String(cand.get("kind", "")) == "boss_weapon" \
			and duel.selected_loadout.size() >= duel._loadout_system.cat_cap("weapon"):
		_pending_replace_kind = "weapon"
	duel._on_boss_reward_chosen(cand)


# C1 商店策略：每步只买一件“买得起且立刻提升”的项；没有就离开。
func _policy_shop_step() -> void:
	var offers: Array = duel._shop_system.shop_offers
	var best := -1
	var best_score := 0.0
	for i in range(offers.size()):
		var o: Dictionary = offers[i]
		if bool(o.get("sold", false)):
			continue
		if duel.gold < int(o.get("price", 0)):
			continue
		var kind := String(o.get("kind", ""))
		if kind != "active" and duel._loadout_system.is_held_this_run(kind, String(o.get("path", ""))):
			continue
		if kind == "active" and duel.consumable_slots.size() >= duel.CONSUMABLE_CAP:
			continue
		var sc := _shop_score(o)
		if sc > best_score:
			best_score = sc
			best = i
	if best < 0:
		duel._on_shop_leave_pressed()
		return
	var offer: Dictionary = offers[best]
	var kind := String(offer.get("kind", ""))
	if kind == "weapon" and duel.selected_loadout.size() >= duel._loadout_system.cat_cap("weapon"):
		duel._on_shop_buy_replace_pressed(offer, _weakest_weapon())
	elif kind == "skill" and duel._shop_system.skill_slots_full():
		duel._on_shop_buy_replace_pressed(offer, _weakest_skill())
	else:
		duel._on_shop_buy_pressed(offer)


func _shop_score(o: Dictionary) -> float:
	var kind := String(o.get("kind", ""))
	var path := String(o.get("path", ""))
	match kind:
		"weapon":
			var wd: WeaponData = load(path)
			if wd != null and duel.current_room != null \
					and ElementCounter.multiplier(String(wd.element), String(duel.current_room.element)) > 1.0:
				return 10.0
			return 7.0
		"skill":
			return 6.0
		"passive":
			return 5.0
		"active":
			var cd: ItemData = load(path)
			if cd != null and String(cd.effect) == "heal" and duel.player_hp < int(duel.player_hp_max * 0.55):
				return 8.0
			return 3.0
	return 1.0


func _record_death() -> void:
	var kind := ""
	var enemy := ""
	if duel.room_index >= 0 and duel.room_index < duel.ROOMS.size():
		kind = String(duel.ROOMS[duel.room_index].kind)
	enemy = String(duel.enemy_name)
	_result["death_room_kind"] = kind
	_result["death_enemy"] = enemy
	_result["death_act"] = int(duel.current_act)
	_result["death_room"] = int(duel.room_index) + 1


func _play_turn(current: Dictionary) -> String:
	var turn_rec := {"turn": int(duel.turn_count), "window": "",
		"enemy_hp": int(duel.enemy_hp), "hp": int(duel.player_hp)}
	if duel.current_gimmick != null and duel.current_gimmick.has_method("rhythm_window"):
		turn_rec["window"] = String(duel.current_gimmick.rhythm_window(duel))
	duel._on_spin_pressed()
	var frames := 0
	var target: String = duel.readability.target_symbol_path
	while frames < 900:
		frames += 1
		if duel.reel_system.spinning:
			var r: int = -1
			if duel.debuffs != null and duel.debuffs.entangle_active():
				r = duel.debuffs.entangle_next(duel.reel_system)
			else:
				r = _next_reel()
			if r >= 0 and not duel.reel_system.reel_stopped[r] and not duel.reel_system.is_absorbing(r):
				var strip: Array = duel.reel_system.reel_strips[r]
				if not strip.is_empty():
					var idx := 0
					for i in range(strip.size()):
						if String(strip[i][0].resource_path) == target:
							idx = i
							break
					duel.reel_system.reel_cursor[r] = idx
					duel.reel_system.lock_reel(r, false, "player")
		elif not duel._busy:
			_finish_turn(current, turn_rec)
			return "OK"
		await get_tree().process_frame
	_finish_turn(current, turn_rec)
	return "TURN_TIMEOUT"


func _finish_turn(current: Dictionary, turn_rec: Dictionary) -> void:
	if current.is_empty() or bool(current.get("finished", false)):
		return
	turn_rec["enemy_hp_end"] = int(duel.enemy_hp)
	turn_rec["hp_end"] = int(duel.player_hp)
	current["turns"] = int(current.get("turns", 0)) + 1
	if String(turn_rec.get("window", "")) != "":
		(current["phases"] as Array).append(String(turn_rec["window"]))
	if not current.has("turn_log"):
		current["turn_log"] = []
	(current["turn_log"] as Array).append(turn_rec)


func _end_room(current: Dictionary, won: bool = false) -> void:
	if current.is_empty() or bool(current.get("finished", false)):
		return
	current["finished"] = true
	current["turns"] = int(duel.turn_count)
	current["hp_end"] = int(duel.player_hp)
	current["enemy_hp_end"] = int(duel.enemy_hp)
	current["armor_end"] = int(duel.enemy_armor)
	_current_room_gimmick(current)
	_path.append(current)
	if won:
		_result["rooms_won"] = maxi(int(_result.get("rooms_won", 0)), int(current.get("room", 0)))
	_result["turns"] = int(_result.get("turns", 0)) + int(current.get("turns", 0))


func _current_room_gimmick(current: Dictionary) -> void:
	var g = duel.current_gimmick
	if g == null:
		return
	if g.has_method("rhythm_window"):
		current["phase_final"] = String(g.rhythm_window(duel))
	for k in ["_phase", "_phase2", "_phase3", "_done"]:
		if g.get(k) != null:
			current[k] = g.get(k)


func _use_consumables() -> void:
	if duel.player_hp < int(duel.player_hp_max * 0.45) and _use_effect("heal"):
		return
	if duel.pending_jam_reel >= 0 or duel.pending_lock_reel >= 0 or duel.pending_chaos or duel.pending_auto_stop:
		_use_effect("purify")


func _use_effect(effect: String) -> bool:
	for item in duel.consumable_slots:
		var data: Resource = load(String(item["path"]))
		if data != null and String(data.effect) == effect:
			duel.consumable_system.use(String(item["uid"]))
			return true
	return false


func _next_reel() -> int:
	for r in range(duel.reel_system.reel_stopped.size()):
		if not duel.reel_system.reel_stopped[r] and not duel.reel_system.has_pending_stop(r):
			return r
	return -1


func _write_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "  "))
		f.close()


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
