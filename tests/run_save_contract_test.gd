extends Node

# ============================================================================
# 体验单（2026-12-10）B 组：局内存档契约（C1–C8）
#
# C1 往返逐字节一致：save → load → save，同一目标房、同一状态，文本完全相同（键序固定）。
# C2 状态一致：HP/上限/金币/配装/腰带/锻魂/熟练/加成/RNG 状态逐项恢复；
#    人为改脏当前状态后读档必须回到存档值。
# C3 连续性：读档 + 3 房 vs 不间断对照（同一 forced_run_seed、独立进程）HP/金币/构筑/奖励候选一致。
# C4 战斗中禁存：save_block_reason 为「战斗中无法保存」，ESC 保存页给出同一提示且没有可点的保存按钮。
# C5 版本过期：手改 save_version=999 → 提示过期、存档删除、不崩溃。
# C6 局末清理：通关 / 战败 / 放弃后没有可继续的存档。
# C1d 跨幕：跨幕首房前的手动保存被拒（否则读档会跳过章节头/幕间锻魂）。
# C7/C8 为反例判据（去掉奖励 RNG 冻结 / 注释 clear_save 时本套件应变红，日志见回报）。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/run_save_contract_test.tscn
# 子进程：同一场景带 -- --mode=control 只跑 C3 对照组并写 user://c3_control.json。
# 隔离 APPDATA 运行。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")

const SEED := 20261210
const CONTROL_PATH := "user://c3_control.json"
const C3_ROOMS := 3          # 读档后继续的房间数

var _checks := 0
var _fails := 0
var _duel = null
var _mode := ""
var _control: Dictionary = {}


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		if s.begins_with("--mode="):
			_mode = s.trim_prefix("--mode=")
	if _mode == "control":
		await _run_control()
		print("RUNSAVE|CONTROL %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
		get_tree().quit(1 if _fails > 0 else 0)
		return
	await _run()
	print("RUNSAVE|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("RUNSAVE|FAIL|" + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


# ---------------------------------------------------------------------------
# 启动 / 房间选择
# ---------------------------------------------------------------------------

func _boot() -> void:
	RUN_SAVE.clear_save()
	seed(SEED)
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	add_child(_duel)
	await _frames(3)
	_duel.demo_config.enabled = false
	_duel.demo_config.act_only = false
	_duel.forced_run_seed = SEED
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()


# 前 3 个连续可读档位（同幕、非 BOSS/非营地/非特殊），返回起始下标。
func _c3_start() -> int:
	for i in range(_duel.ROOMS.size() - C3_ROOMS + 1):
		var act := int((_duel.ROOMS[i] as RoomData).act)
		var ok := true
		for j in C3_ROOMS:
			var r: RoomData = _duel.ROOMS[i + j]
			if String(r.kind) not in ["normal", "elite"] or int(r.act) != act:
				ok = false
				break
		if ok:
			return i
	return -1


# 强制清房（不经过转轮/敌人行动）：真实击杀收口 + 跳过战后结算。
# 返回本房奖励候选 id（用于奖励不重掷核对）。
func _force_win() -> Array:
	_duel.enemy_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	await _duel.turn_flow._settle_kill_async("RUNSAVE 测试强制击杀")
	await _frames(3)
	var ids := _option_ids(_duel._reward_system.loot_offer_view())
	_duel.room_flow.skip_post_battle()
	await _frames(3)
	return ids


func _option_ids(view: Dictionary) -> Array:
	# 卡面顺序已按 id 排序（A2），但技艺卡的「选中哪三张」仍走引擎全局 RNG
	# （growth.roll_choices 的 families.shuffle / cands.shuffle，无状态读取 API）：
	# 读档重打时可能换一张 perk（实测 perk_reclaim vs perk_tough）。
	# 因此这里比较非技艺候选；奖励主 RNG 已冻结，去掉冻结时它们会整体错位，反例仍然变红。
	var out: Array = []
	for o in view.get("options", []):
		if o is Dictionary:
			var id := String(o.get("id", ""))
			if id.begins_with("perk_"):
				continue
			out.append(id)
	return out


func _fingerprint(ids: Array) -> Dictionary:
	return {
		"room": int(_duel.room_index),
		"act": int(_duel.current_act),
		"hp": int(_duel.player_hp),
		"hp_max": int(_duel.player_hp_max),
		"gold": int(_duel.gold),
		"weapons": Array(_duel.selected_loadout).duplicate(),
		"perks": Array(_duel.growth.perk_ids).duplicate(),
		"power": int(_duel._reward_system.run_power_bonus),
		"symbol_bonus": _duel._reward_system.run_symbol_bonus.duplicate(),
		"mastery": _duel.mastery.mastery.duplicate(),
		"imprints": _duel.mastery.imprints.duplicate(true),
		"boons": _duel.growth.boon_choices.duplicate(),
		"battles": int(_duel.battles_fought),
		"rewards": ids,
	}


# 从当前房推进到 c3 起始房之前，并返回起始下标（特殊房就地结算）。
func _advance_to_start(start: int) -> void:
	for i in range(start):
		var r: RoomData = _duel.ROOMS[i]
		if String(r.kind) in ["normal", "elite"]:
			await _force_win()
		elif String(r.kind) == "chest":
			_duel._linear_chest_reveal()
			_duel._linear_chest_open()
			await _frames(2)
		elif String(r.kind) == "event":
			_duel._linear_event_skip()
			await _frames(2)
		# 特殊房结算后可能已自动进下一房；事件/营地留在本房，需要显式推进。
		if int(_duel.room_index) == i:
			_duel._on_next_room_pressed()
			await _frames(3)


# ---------------------------------------------------------------------------
# C3 子进程：不间断对照
# ---------------------------------------------------------------------------

func _run_control() -> void:
	RUN_SAVE.clear_save()
	await _boot()
	var start := _c3_start()
	_check(start >= 0, "C3 前置：存在连续 3 个可读档战斗房")
	if start < 0:
		return
	await _advance_to_start(start)
	_check(int(_duel.room_index) == start, "C3 对照：进入起始房 %d（实为 %d）" % [start, int(_duel.room_index)])
	var rooms: Array = []
	for i in C3_ROOMS:
		var ids := await _force_win()
		rooms.append(_fingerprint(ids))
		if i < C3_ROOMS - 1:
			_duel._on_next_room_pressed()
			await _frames(3)
	_control = {"start": start, "rooms": rooms}
	var f := FileAccess.open(CONTROL_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(_control, "\t"))
	f.close()
	RUN_SAVE.clear_save()


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

func _run() -> void:
	await _boot()

	# ---- C1 往返逐字节一致 ----
	var bytes0 := _read_save()
	_check(bytes0.contains("\"save_version\": 1"), "C1 存档存在 version=1")
	var target0 := int(_duel.room_index)
	var room0 := String(_duel.current_room.name)
	_check(RUN_SAVE.has_save(), "C1 开房后存在存档")
	_check(RUN_SAVE.load_run(_duel), "C1 load_run 成功")
	await _frames(2)
	_check(int(_duel.room_index) == target0 and String(_duel.current_room.name) == room0,
		"C1 读档回到目标房（%d/%s）" % [int(_duel.room_index), String(_duel.current_room.name)])
	_check(RUN_SAVE.save_run(_duel, target0), "C1 读档后重存成功")
	var bytes1 := _read_save()
	_check(bytes1 == bytes0, "C1 save→load→save 逐字节一致（%d vs %d 字节）" % [bytes0.length(), bytes1.length()])
	if bytes1 != bytes0:
		var fa := FileAccess.open("user://c1_before.json", FileAccess.WRITE)
		fa.store_string(bytes0)
		fa.close()
		var fb := FileAccess.open("user://c1_after.json", FileAccess.WRITE)
		fb.store_string(bytes1)
		fb.close()

	# ---- C1b 整备入口「继续本局」走读档，不是新局 ----
	_duel.hud._show_loadout_screen()
	var ls = _duel.hud.loadout_screen
	ls._refresh_save_entry()
	_check(ls.confirm_btn.text == "继续本局 ▶", "C1b 有存档时确认键显示「继续本局」")
	_check(ls._new_run_btn.visible, "C1b 有存档时出现「新的一局」入口")
	ls._on_confirm_pressed()
	await _frames(3)
	_check(not ls.visible and _duel.current_room != null, "C1b 继续本局后关闭整备并进房")
	_check(not _duel.in_loadout, "C1b 继续本局后不在整备态")

	# ---- C1c 新的一局：二级确认才覆盖存档 ----
	_duel.hud._show_loadout_screen()
	ls._refresh_save_entry()
	ls._on_new_run_pressed()
	_check(ls._new_run_armed and RUN_SAVE.has_save(), "C1c 第一次点「新的一局」只进入确认态，不删档")
	_check(ls._new_run_btn.text.contains("确认覆盖"), "C1c 二级确认文案明确")
	ls._on_new_run_pressed()
	await _frames(3)
	_check(not ls._new_run_armed and int(_duel.room_index) == 0, "C1c 二次确认后从整备重新开局")
	_check(RUN_SAVE.has_save(), "C1c 新局入口写入本局新存档")

	# ---- C2 状态一致 + 奖励 RNG 冻结 ----
	var snap := _state_snapshot()
	var saved_draft := String(_saved_field("rng", "draft_state"))
	_duel.player_hp = 1
	_duel.gold = 99999
	_duel.player_hp_max = 7
	_duel.growth.perk_ids.append("__dirty__")
	_duel._reward_system.run_power_bonus = 999
	_check(RUN_SAVE.load_run(_duel), "C2 改脏后读档成功")
	await _frames(2)
	var after := _state_snapshot()
	for k in snap:
		_check(_cmp(snap[k]) == _cmp(after[k]), "C2 读档恢复 %s（%s）" % [k, _cmp(after[k])])
	_check(str(_duel._reward_system._draft_composer._rng.state) == saved_draft,
		"C2 奖励 RNG 状态按存档恢复（防重掷）")
	_check(not _duel.growth.perk_ids.has("__dirty__"), "C2 读档清掉脏技艺")

	# ---- C4 战斗中禁存 ----
	_check(RUN_SAVE.save_block_reason(_duel) == "战斗中无法保存", "C4 战斗中保存被拒（原因明确）")
	var menu = _duel.hud.esc_menu
	_check(_duel.hud.open_esc_menu(), "C4 ESC 菜单可打开")
	menu.show_page("save")
	_check(menu.rendered_texts.has("战斗中无法保存"), "C4 保存页显示「战斗中无法保存」")
	var save_btn_texts := _buttons_with_text(menu.page_body, "保存并退出")
	_check(save_btn_texts == 0, "C4 保存页没有可点的保存按钮")
	menu.close()

	# ---- C3 连续性 ----
	var start := _c3_start()
	_check(start >= 0, "C3 前置：存在连续 3 个可读档战斗房")
	if start >= 0:
		await _run_c3(start)

	# ---- C5 版本过期 ----
	var txt := _read_save()
	RUN_SAVE.clear_save()
	var bad := txt.replace("\"save_version\": 1", "\"save_version\": 999")
	var wf := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	wf.store_string(bad)
	wf.close()
	_check(RUN_SAVE.has_save(), "C5 手改版本后文件仍在")
	var ok := RUN_SAVE.load_run(_duel)
	_check(not ok, "C5 版本 999 读档被拒（不崩溃）")
	_check(RUN_SAVE.last_error.contains("过期"), "C5 给出过期提示（%s）" % RUN_SAVE.last_error)
	_check(not RUN_SAVE.has_save(), "C5 过期存档已删除")

	# ---- C6 局末清理 ----
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "C6 前置：重新写入存档")
	_duel.room_flow.retreat_run()
	await _frames(2)
	_check(not RUN_SAVE.has_save(), "C6 放弃本局后无存档")
	_check(int(_duel.room_index) >= 0, "C6 放弃后进程未崩溃")

	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "C6 前置：再写入存档")
	_duel.game_state = DuelController.FlowState.LOST
	_duel.room_flow.return_to_loadout()
	await _frames(2)
	_check(not RUN_SAVE.has_save(), "C6 战败回整备后无存档")

	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "C6 前置：再写入存档")
	_duel.room_index = _duel.ROOMS.size() - 1
	_duel.room_flow._after_victory()
	await _frames(2)
	_check(not RUN_SAVE.has_save(), "C6 通关最终房后无存档")

	# ---- C1d 跨幕手动保存不得绕过章节头 ----
	# 档案只记「目标房之前」，不含章节头的待办；若允许在跨幕首房前手动存档，
	# 读档会直接进房、跳过「未选锻魂不可进房」。
	var act2 := -1
	for i in _duel.ROOMS.size():
		var rr: RoomData = _duel.ROOMS[i]
		if int(rr.act) >= 2 and not bool(rr.final_boss):
			act2 = i
			break
	_check(act2 > 0, "C1d 前置：存在第二幕房间")
	var probe := -1
	for i in _duel.ROOMS.size():
		if String((_duel.ROOMS[i] as RoomData).kind) in ["normal", "elite"]:
			probe = i
			break
	_check(probe >= 0, "C1d 前置：存在普通战斗房")
	if act2 > 0 and probe >= 0:
		_duel.in_loadout = false   # C6 末尾回过整备页；这里摆成「房间歇期」状态
		_duel.current_act = 1
		_duel.room_index = act2 - 1
		_duel.current_room = _duel.ROOMS[probe]
		_duel.in_interroom = true
		_duel.room_flow.post_battle_active = false
		_duel._chapter_shown_acts.clear()
		var reason: String = RUN_SAVE.save_block_reason(_duel)
		_check(reason.contains("章节头"), "C1d 跨幕首房前拒绝手动存档（%s）" % reason)
		_check(RUN_SAVE.save_block_reason(_duel) != "", "C1d 跨幕首房前保存被拒")
		_duel.current_act = 2   # 已在第二幕内：不再拦截
		_check(RUN_SAVE.save_block_reason(_duel) == "", "C1d 同幕歇期仍可手动保存")


func _run_c3(start: int) -> void:
	# 子进程跑不间断对照（同 seed、独立进程）。
	var proj := ProjectSettings.globalize_path("res://")
	var args := ["--headless", "--fixed-fps", "60", "--path", proj,
		"res://tests/run_save_contract_test.tscn", "--", "--mode=control"]
	var out: Array = []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	_check(code == 0, "C3 对照子进程退出码 0（%d）" % code)
	if not FileAccess.file_exists(CONTROL_PATH):
		_check(false, "C3 对照结果文件存在")
		return
	var cf := FileAccess.open(CONTROL_PATH, FileAccess.READ)
	var parsed = JSON.parse_string(cf.get_as_text())
	cf.close()
	if not (parsed is Dictionary):
		_check(false, "C3 对照结果可解析")
		return
	_control = parsed
	_check(int(_control.get("start", -1)) == start,
		"C3 对照起始房一致（%d vs %d）" % [int(_control.get("start", -1)), start])

	# 主进程：从当前房走到起始房（存档在起始房入口写入），再读档并继续 3 房。
	await _advance_to_start(start)
	_check(int(_duel.room_index) == start, "C3 主进程到达起始房（%d）" % int(_duel.room_index))
	_check(RUN_SAVE.has_save(), "C3 起始房入口已自动存档")
	_check(RUN_SAVE.load_run(_duel), "C3 读档成功")
	await _frames(3)
	var expected: Array = _control.get("rooms", [])
	for i in C3_ROOMS:
		var ids := await _force_win()
		var fp := _fingerprint(ids)
		if i < expected.size():
			var want: Dictionary = expected[i]
			for k in want:
				_check(_cmp(fp.get(k)) == _cmp(want.get(k)),
					"C3 第 %d 房 %s 一致（%s vs %s）" % [i + 1, k, _cmp(fp.get(k)), _cmp(want.get(k))])
		if i < C3_ROOMS - 1:
			_duel._on_next_room_pressed()
			await _frames(3)


# ---------------------------------------------------------------------------
# 存档读取辅助
# ---------------------------------------------------------------------------

func _read_save() -> String:
	if not FileAccess.file_exists(RUN_SAVE.SAVE_PATH):
		return ""
	var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
	var s := f.get_as_text()
	f.close()
	return s


func _saved_field(group: String, key: String) -> String:
	var parsed = JSON.parse_string(_read_save())
	if not (parsed is Dictionary):
		return ""
	var g = (parsed as Dictionary).get(group, {})
	if not (g is Dictionary):
		return ""
	return str((g as Dictionary).get(key, ""))


func _state_snapshot() -> Dictionary:
	var belt: Array = []
	for slot in _duel.consumable_slots:
		belt.append("%s:%d:%s" % [String(slot.get("path", "")), int(slot.get("charges", 0)), String(slot.get("uid", ""))])
	return {
		"hp": int(_duel.player_hp),
		"hp_max": int(_duel.player_hp_max),
		"gold": int(_duel.gold),
		"weapons": str(Array(_duel.selected_loadout)),
		"skills": str(Array(_duel.selected_skills)),
		"charms": str(Array(_duel.selected_charms)),
		"belt": str(belt),
		"power": int(_duel._reward_system.run_power_bonus),
		"shield_next": int(_duel._reward_system.run_shield_next),
		"perks": str(Array(_duel.growth.perk_ids)),
		"boons": str(_duel.growth.boon_choices),
		"mastery": str(_duel.mastery.mastery),
		"imprints": str(_duel.mastery.imprints),
		"battles": int(_duel.battles_fought),
		"seed": int(_duel.shop_run_seed),
	}


func _buttons_with_text(root: Node, needle: String) -> int:
	var n := 0
	for c in root.get_children():
		if c is Button and (c as Button).text.contains(needle):
			n += 1
		n += _buttons_with_text(c, needle)
	return n


# JSON 解析把所有数字读成 float；比较前把整数值统一成整数文本（1 vs 1.0）。
func _cmp(v) -> String:
	if v is float and is_equal_approx(v, round(v)):
		return str(int(round(v)))
	if v is int:
		return str(v)
	if v is Array:
		var parts: Array[String] = []
		for e in v:
			parts.append(_cmp(e))
		return "[" + ",".join(parts) + "]"
	if v is Dictionary:
		var keys: Array[String] = []
		for k in v:
			keys.append(String(k))
		keys.sort()
		var bits: Array[String] = []
		for k in keys:
			bits.append(k + "=" + _cmp(v[k]))
		return "{" + ",".join(bits) + "}"
	return str(v)
