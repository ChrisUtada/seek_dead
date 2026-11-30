extends Node

# ============================================================================
# I7 结构化通关驱动（仅测试侧，2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i7_full_flow_driver.tscn
#
# 约束：不改生产数值/权重/牌谱/种子/构筑顺序；不开无敌、不跳房、不直接改伤害。
# 只使用既有流程 + 固定选择规则：
#   · 固定 seed，默认构筑（真实可用武器/技能/消耗品/护符）
#   · 完美目押（既有 readability 目标符号）+ 低血/受干扰时使用真实消耗品
#   · 奖励永远选第一个合法项；满武器槽替换第一个槽；商店只离开不购买
# 记录：逐房 act/kind/name/HP/回合/BOSS 相位窗口，终局结算与完整 JSON 路径。
# ============================================================================

var RUN_SEED := 20261130
const TIME_SCALE := 40.0
const OUT_PATH := "user://i7_full_flow_path.json"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"

var duel: DuelController
var _path: Array = []
var _room_sequence: Array = []
var _last_seen := -999
var _result: Dictionary = {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			RUN_SEED = int(arg.substr(7))
	Engine.time_scale = TIME_SCALE
	seed(RUN_SEED)
	duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	duel.demo_config.enabled = false
	add_child(duel)
	await _wait(0.35)
	duel.readability.apply_preset("readable")
	duel._confirm_loadout()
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
	get_tree().quit(0 if String(_result.get("terminal", "")) == "WON_GAME" else 3)


func _drive() -> void:
	_result = {"terminal": "RUNNING", "rooms_won": 0, "rooms_total": duel.ROOMS.size(),
		"turns": 0, "gold": 0, "hp": 0, "hp_max": 0, "growth": "", "mastery": "", "relics": 0}
	var frames := 0
	var current := {}
	var last_room := -999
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
			if not duel.selected_loadout.is_empty():
				duel.hud._on_replace_chosen(String(duel.selected_loadout[0]))
			else:
				duel.hud._on_replace_cancelled()
			await get_tree().process_frame
			continue
		if duel.hud.meta_screen.visible:
			_result["terminal"] = "WON_GAME"
			_end_room(current, true)
			break
		if duel.game_state == DuelController.FlowState.LOST:
			_result["terminal"] = "LOST"
			_end_room(current)
			break
		if duel.in_interroom:
			duel._on_next_room_pressed()
			await get_tree().process_frame
			if duel._chapter_intro != null and duel._chapter_intro.visible:
				duel._chapter_intro.continue_btn.pressed.emit()
			continue
		if duel.game_state == DuelController.FlowState.WON:
			_end_room(current, true)
			var is_boss_offer := false
			for c in duel.reward_choices:
				if String(c.get("kind", "")).begins_with("boss_"):
					is_boss_offer = true
					break
			if is_boss_offer and not duel.reward_choices.is_empty():
				duel._on_boss_reward_chosen(duel.reward_choices[0])
			elif duel.room_flow.post_battle_active:
				if duel.room_flow.post_battle_has_growth():
					duel.room_flow.auto_pick_post_battle(["growth"])
				else:
					duel.room_flow.auto_pick_post_battle(["build", "supply"])
			else:
				duel._on_reward_skip_pressed()
			await get_tree().process_frame
			continue
		if duel.hud.shop_screen_is_open():
			duel._on_shop_leave_pressed()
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
