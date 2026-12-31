extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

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
# 体验单（2026-12-10）第 4 单新增：
# D1 随机流位置：同一 forced_run_seed，父进程「存档 → 读档后 3 个节点」与独立子进程
#    「不间断 3 个节点」的三次候选 (kind,id,奖励) 完全一致（A 组验收）。
# D2 技艺三张冻结：生成时入档 pending_perk_choices；读档按 id 原序放回、不重抽；
#    选中 / 离开该屏清空（B 组验收）。
# D3 旧档兼容：删掉 rng.streams 的旧档仍可读，只打「本档不含随机流位置」警告。
#
# 体验单（2026-12-11）A 组新增：
# A4 ① 读档后成长位卡 id 不变（技艺 pick 与铭印 pick 均冻结入档，按 id 还原）；
# A4 ② 重抽 = 新一次生成：技艺池与重抽前不同（无重叠），重抽后清掉旧 pick；
# A4 ③ 重抽不改变池外状态（已拥有技艺 / 金币 / 血量）。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/run_save_contract_test.tscn
# 子进程：同一场景带 -- --mode=control 只跑 C3 对照组并写 user://c3_control.json；
#         --mode=nodes-control 跑 D1 不间断节点对照并写 user://d1_nodes_control.json。
# 隔离 APPDATA 运行。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")

const SEED := 20261210
const CONTROL_PATH := "user://c3_control.json"
const NODES_CONTROL_PATH := "user://d1_nodes_control.json"
const C3_ROOMS := 3          # 读档后继续的房间数
const D1_NODES := 3          # 读档后继续的节点数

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
	if _mode == "nodes-control":
		await _run_nodes_control()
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

func _boot(force_linear: bool = false) -> void:
	RUN_SAVE.clear_save()
	seed(SEED)
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	# C3 对照组是线性存档语义：子进程在 release 口径下也必须走线性 ROOMS，
	# 否则 _c3_start() 在空 ROOMS 上返回 -1，对照结果文件不会生成。
	# 只覆盖测试实例，不改生产判定（node_mode_override 是测试/探针专用开关）。
	if force_linear:
		_duel.node_mode_override = false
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
	# 技艺卡的「选中哪三张」在战利品生成时才 roll，而 C3 的存档点在房间入口（三张尚未生成）；
	# 对照进程与读档进程到这里时全局 RNG 位置不同，因此三张仍会变。B 组冻结只保证
	# 「存档时已经生成的三张」不被读档重抽（见 D2），不改变这一处的比较口径，故仍比较非技艺候选。
	# 奖励主 RNG 已冻结，去掉冻结时它们会整体错位，反例仍然变红。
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
	await _boot(true)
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
# D1 子进程：不间断 3 节点对照
# ---------------------------------------------------------------------------

func _drive_rn_steps(rn, count: int, out: Array) -> void:
	for i in count:
		var n: Dictionary = rn.current_node()
		var kind := String(n.get("kind", ""))
		if rn.is_reel_node():
			rn.prepare_current()
			var rr = rn.route_reel
			if rr == null or rr.cells.is_empty():
				out.append({"i": i, "node": rn.index, "empty": true})
				rn.advance()
				continue
			if rn.reel_requires_spin():
				rr.spin()
				rr.advance(0.44 + 0.17 * float(i))
				rr.stop()
				rr.advance(0.13)
				rn.commit_reel_result()
			else:
				rn.choose(0)
			var r: RoomData = rn.materialize_node()
			out.append({
				"i": i, "node": rn.index, "kind": kind,
				"res": String(rr.chosen.get("room_path", rr.chosen.get("special_kind", ""))),
				"materialized": String(r.resource_path) if r != null else "",
				"cells": rr.cells.duplicate(true),
			})
		else:
			rn.materialize_node()
			out.append({"i": i, "node": rn.index, "kind": kind})
		rn.advance()


func _run_nodes_control() -> void:
	await _boot()
	_duel.node_mode_override = true
	_duel.run_nodes = null
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	rn.prepare_current()
	var out: Array = []
	_drive_rn_steps(rn, D1_NODES, out)
	var f := FileAccess.open(NODES_CONTROL_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "	"))
	f.close()
	RUN_SAVE.clear_save()
	print("RUNSAVE|NODES-CONTROL PASS")
	get_tree().quit(0)


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

func _run() -> void:
	await _boot()

	# ---- D1 A 组：随机流位置（读档后 3 节点 vs 不间断 3 节点）----
	await _run_nodes_rng_acceptance()
	# 夹具迁移：D1 之后全部是线性存档语义；固定走线性分支，保证 save/load 判定一致。
	_duel.node_mode_override = false
	_duel.run_nodes = null

	# ---- D2 B 组：技艺三张冻结入档 ----
	await _run_perk_freeze_acceptance()

	# ---- A 组：铭印候选集与最终选择冻结 ----
	await _run_imprint_freeze_acceptance()

	# ---- D3 旧档兼容：缺随机流位置只警告、不拒读 ----
	await _run_legacy_stream_acceptance()
	_duel.growth.clear_pending_perk_choices()
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "D 前置：重写干净存档")

	# ---- C1 往返逐字节一致 ----
	var bytes0 := _read_save()
	_check(bytes0.contains("\"save_version\": 3"), "C1 存档存在 version=3")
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
	var bad := txt.replace("\"save_version\": 3", "\"save_version\": 999")
	var wf := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	wf.store_string(bad)
	wf.close()
	_check(RUN_SAVE.has_save(), "C5 手改版本后文件仍在")
	var ok := RUN_SAVE.load_run(_duel)
	_check(not ok, "C5 版本 999 读档被拒（不崩溃）")
	_check(RUN_SAVE.last_error.contains("过期"), "C5 给出过期提示（%s）" % RUN_SAVE.last_error)
	_check(not RUN_SAVE.has_save(), "C5 过期存档已删除")

	# ---- C5b 版本 1 / 2 旧局按过期处理（SAVE_VERSION=3，不迁移）----
	RUN_SAVE.clear_save()
	var meta_before: Dictionary = _duel.meta.duplicate(true)
	var v1 := txt.replace("\"save_version\": 3", "\"save_version\": 1")
	var vf := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	vf.store_string(v1)
	vf.close()
	_check(RUN_SAVE.has_save(), "C5b 手写版本 1 存档后文件存在")
	_check(not RUN_SAVE.load_run(_duel), "C5b 版本 1 旧局读档被拒（不静默错载）")
	_check(RUN_SAVE.last_error.contains("过期"), "C5b 版本 1 给出过期提示（%s）" % RUN_SAVE.last_error)
	_check(not RUN_SAVE.has_save(), "C5b 版本 1 存档已清理")
	_check(_duel.meta == meta_before, "C5b 过期回整备保留大厅/元进度")
	var v2 := txt.replace("\"save_version\": 3", "\"save_version\": 2")
	var vf2 := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	vf2.store_string(v2)
	vf2.close()
	_check(not RUN_SAVE.load_run(_duel) and not RUN_SAVE.has_save() and _duel.meta == meta_before,
		"C5b 版本 2 旧局按过期清理且保留大厅元进度")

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

	# ---- C7 节点模式战斗中强退后从整备页「继续本局」不得残留 in_interroom 卡死按钮 ----
	await _run_midbattle_node_resume_operable()


func _run_midbattle_node_resume_operable() -> void:
	RUN_SAVE.clear_save()
	_duel.node_mode_override = true
	_duel._reset_run_state()
	_duel.shop_run_seed = SEED + 77
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	rn.prepare_current()
	_duel.run_nodes = rn
	var rr = rn.route_reel
	if rr != null and rn.reel_requires_spin():
		rr.spin()
		rr.advance(0.45)
		rr.stop()
		rr.advance(0.20)
		rn.commit_reel_result()
	_duel._node_enter_current()
	await _frames(2)
	_check(not _duel.in_interroom and RUN_SAVE.has_save(), "C7 前置：节点战斗房进入后已自动落盘且不在歇期")
	_duel.hud._show_loadout_screen()
	var ls = _duel.hud.loadout_screen
	ls._reload_save_cache()
	ls._refresh_save_entry()
	ls._on_confirm_pressed()
	await _frames(2)
	_check(not _duel.in_loadout, "C7 读档后已离开整备页")
	_check(not _duel.in_interroom, "C7 节点战斗房强退读档后 in_interroom=false（按钮不失灵）")
	_check(_duel.game_state == DuelController.FlowState.PLAYING, "C7 读档后处于 PLAYING 战斗态")
	_check(not _duel.hud.route_reel_visible(), "C7 读档进战斗后路线转轮已收起")
	_duel._on_spin_pressed()
	await _frames(1)
	_check(bool(_duel.reel_system.spinning) or bool(_duel._busy), "C7 读档后点击 SPIN 可正常起转")
	if _duel.turn_flow != null:
		_duel.turn_flow.cancel_active_turn()
	_duel.node_mode_override = false
	_duel.run_nodes = null


func _run_nodes_rng_acceptance() -> void:
	var proj := ProjectSettings.globalize_path("res://")
	var args := ["--headless", "--fixed-fps", "60", "--path", proj,
		"res://tests/run_save_contract_test.tscn", "--", "--mode=nodes-control"]
	var out: Array = []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	_check(code == 0, "D1 不间断节点对照子进程退出码 0（%d）" % code)
	var want: Array = []
	if FileAccess.file_exists(NODES_CONTROL_PATH):
		var cf := FileAccess.open(NODES_CONTROL_PATH, FileAccess.READ)
		var parsed = JSON.parse_string(cf.get_as_text())
		cf.close()
		if parsed is Array:
			want = parsed
	_check(want.size() == D1_NODES, "D1 对照产出 %d 个节点记录（%d）" % [D1_NODES, want.size()])

	_duel.node_mode_override = true
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	rn.prepare_current()
	_duel.run_nodes = rn
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "D1 节点 1 待机冻结条带与随机流入档")
	_duel.run_nodes = null
	_check(RUN_SAVE.load_run(_duel), "D1 读档恢复节点状态")
	await _frames(2)
	_check(_duel.run_nodes != null and _duel.run_nodes.route_reel != null
		and String(_duel.run_nodes.route_reel.state) == "idle", "D1 读档后节点 1 恢复同一条带待机态")
	if _duel.run_nodes == null or want.size() < D1_NODES:
		return
	var got: Array = []
	_drive_rn_steps(_duel.run_nodes, D1_NODES, got)
	_check(got.size() == want.size(), "D1 读档后同样推进 %d 节点（%d）" % [D1_NODES, got.size()])
	for i in mini(got.size(), want.size()):
		_check(_cmp(got[i]) == _cmp(want[i]),
			"D1 第 %d 个节点条带与停轮落点一致（读档不重洗）" % (i + 1))


func _run_perk_freeze_acceptance() -> void:
	if _duel.growth == null:
		_check(false, "D2 前置：growth 系统存在")
		return
	var frozen: Array = _duel.growth.roll_choices()
	var ids: Array = []
	for v in frozen:
		ids.append(String((v as Dictionary).get("id", "")))
	_check(ids.size() == 3, "D2 生成三张技艺候选（%d）" % ids.size())
	# ---- A4②：重抽 = 新一次生成，技艺池必须换，且不改变池外状态 ----
	var before_perks := str(Array(_duel.growth.perk_ids))
	var before_gold := int(_duel.gold)
	var before_hp := int(_duel.player_hp)
	var rerolled: Array = _duel.growth.reroll_perk_choices()
	var re_ids: Array = []
	for v in rerolled:
		re_ids.append(String((v as Dictionary).get("id", "")))
	_check(_cmp(_duel.growth.pending_perk_choices) == _cmp(re_ids), "A4② 重抽后冻结候选即新一批")
	_check(re_ids.size() >= 1, "A4② 重抽后仍有候选（%d）" % re_ids.size())
	var overlap := 0
	for pid in re_ids:
		if ids.has(pid):
			overlap += 1
	_check(overlap == 0, "A4② 重抽后技艺池与重抽前不同（重叠 %d 张）" % overlap)
	_check(_duel.growth.pending_perk_pick == "", "A4② 重抽清掉旧的最终选择")
	_check(str(Array(_duel.growth.perk_ids)) == before_perks, "A4③ 重抽不改变已拥有技艺")
	_check(int(_duel.gold) == before_gold and int(_duel.player_hp) == before_hp, "A4③ 重抽不改变金币/血量")
	# 回到重抽前的冻结批（重抽一次 = 新生成；本套件后续按第一批核对入档）。
	_duel.growth.pending_perk_choices.clear()
	for pid in ids:
		_duel.growth.pending_perk_choices.append(pid)
	# ---- A1/A4①：最终展示的那一张也冻结，读档直接还原 ----
	var picked: Dictionary = _duel.growth.pick_frozen_perk()
	var pick_id := String(picked.get("id", ""))
	_check(pick_id != "", "A1 最终展示的那一张已选出（%s）" % pick_id)
	_check(String(_duel.growth.pick_frozen_perk().get("id", "")) == pick_id, "A1 重复调用返回同一张")
	# 夹具迁移：D2 只需要一个可存档的歇期房。
	# 线性口径读档会用 _build_run() 重建 ROOMS，所以优先复用已有序列里的房；
	# 只有节点口径可能还没有房（首个岔路未选）时才追加。追加后若让 room_index 超过
	# 重建后的房数，load_run 会按「目标房失效」删档，后续断言全部级联失败。
	var probe_room: RoomData = null
	for i in _duel.ROOMS.size():
		var r: RoomData = _duel.ROOMS[i]
		if r != null and String(r.kind) in ["normal", "elite"]:
			probe_room = r
			_duel.room_index = i
			break
	if probe_room == null:
		probe_room = TestRooms.first_by(_duel, 1, "normal")
		if probe_room != null:
			_duel.ROOMS.append(probe_room)
			_duel.room_index = _duel.ROOMS.size() - 1
	if probe_room != null:
		_duel.current_room = probe_room
		_duel.current_act = int(probe_room.act)
	_duel.in_interroom = true
	_duel._chapter_pending_next_idx = -1
	_duel.room_flow.post_battle_active = false
	_check(probe_room != null and RUN_SAVE.save_run(_duel, int(_duel.room_index)), "D2 三张冻结 + 最终选择写入存档")
	_check(_cmp(ids) == _cmp(_saved_top("pending_perk_choices")), "D2 存档里的 id 与顺序和生成时一致")
	_check(str(_saved_top("pending_perk_pick")) == pick_id, "A4① 存档里的最终选择与展示一致（%s）" % pick_id)
	# 清掉内存再读档：必须从存档按 id 放回，而不是沿用内存或重抽。
	_duel.growth.pending_perk_choices.clear()
	_duel.growth.pending_perk_pick = ""
	_check(RUN_SAVE.load_run(_duel), "D2 读档成功")
	await _frames(2)
	var restored: Array = []
	restored.assign(_duel.growth.pending_perk_choices)
	_check(_cmp(restored) == _cmp(ids), "D2 读档后三张 id 与顺序逐项一致")
	_check(_duel.growth.pending_perk_pick == pick_id, "A4① 读档后最终选择仍是同一张（%s）" % _duel.growth.pending_perk_pick)
	_check(String(_duel.growth.pick_frozen_perk().get("id", "")) == pick_id, "A4① 读档后成长位展示卡 id 不变")
	var again: Array = _duel.growth.roll_choices()
	var again_ids: Array = []
	for v in again:
		again_ids.append(String((v as Dictionary).get("id", "")))
	_check(_cmp(again_ids) == _cmp(ids), "D2 读档后重入同一屏不重抽")
	if not ids.is_empty():
		_check(_duel.growth.pick(String(ids[0])), "D2 选中冻结卡之一成功")
		_check(_duel.growth.pending_perk_choices.is_empty(), "D2 选中后清空冻结候选")
		_check(_duel.growth.pending_perk_pick == "", "D2 选中后清空冻结的最终选择")
		_check(RUN_SAVE.load_run(_duel), "D2 选中后读档回到基线")
		await _frames(2)


func _run_imprint_freeze_acceptance() -> void:
	var pb = _duel._post_battle
	if pb == null or _duel.selected_loadout.is_empty():
		_check(false, "A 组前置：战后系统与已装备武器存在")
		return
	var path := String(_duel.selected_loadout[0])
	var pool: Array = _duel.mastery.imprint_choices(path)
	if pool.is_empty():
		_check(false, "A 组前置：该武器有可用铭印")
		return
	if not _duel.mastery.owed.has(path):
		_duel.mastery.owed.append(path)
	var g: Dictionary = pb.build_growth("normal")
	var ids: Array = pb.pending_imprint_choices.get(path, [])
	var pick := String(pb.pending_imprint_pick.get(path, ""))
	_check(not ids.is_empty(), "A1 铭印候选集已冻结（%d）" % ids.size())
	_check(ids.has(pick), "A1 铭印最终选择在冻结候选内（%s）" % pick)
	_check(String(g.get("growth_id", "")) == pick, "A1 成长位展示的就是冻结的那张（%s）" % pick)
	# 存档 → 清内存 → 读档：候选集与最终选择必须按 id 放回。
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "A1 铭印冻结写入存档")
	var saved_ids = _saved_top("pending_imprint_choices")
	var saved_pick = _saved_top("pending_imprint_pick")
	_check(saved_ids is Dictionary and _cmp((saved_ids as Dictionary).get(path, [])) == _cmp(ids),
		"A1 存档候选集与内存一致")
	_check(saved_pick is Dictionary and String((saved_pick as Dictionary).get(path, "")) == pick,
		"A1 存档最终选择与内存一致")
	pb.pending_imprint_choices.clear()
	pb.pending_imprint_pick.clear()
	pb.queue.clear()
	_check(RUN_SAVE.load_run(_duel), "A1 铭印冻结读档成功")
	await _frames(2)
	_check(_cmp(_duel._post_battle.pending_imprint_choices.get(path, [])) == _cmp(ids),
		"A4① 读档后铭印候选集逐项一致")
	_check(String(_duel._post_battle.pending_imprint_pick.get(path, "")) == pick,
		"A4① 读档后铭印最终选择不变")
	var g2: Dictionary = _duel._post_battle.build_growth("normal")
	_check(String(g2.get("growth_id", "")) == pick, "A4① 读档后成长位展示卡 id 不变")
	# A2：重抽清掉冻结并重新生成；池中还有其他候选时必须换一张。
	_duel._post_battle.reroll_choices()
	_check(_duel._post_battle.pending_imprint_choices.is_empty()
		and _duel._post_battle.pending_imprint_pick.is_empty(), "A2 铭印重抽清掉旧冻结")
	_duel._post_battle.build_growth("normal")
	var new_ids: Array = _duel._post_battle.pending_imprint_choices.get(path, [])
	var new_pick := String(_duel._post_battle.pending_imprint_pick.get(path, ""))
	_check(not new_ids.is_empty(), "A2 铭印重抽后重新冻结候选")
	if pool.size() > 1:
		_check(new_pick != pick, "A2 铭印重抽后换了一张（%s → %s）" % [pick, new_pick])
	# 清理：不把测试用的 owed 留进后续存档。
	_duel._post_battle.clear_pending_choices()
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "A 组清理：重写干净存档")
	_check(RUN_SAVE.load_run(_duel), "A 组清理：读档回基线")
	await _frames(2)


func _run_legacy_stream_acceptance() -> void:
	var parsed = JSON.parse_string(_read_save())
	if not (parsed is Dictionary):
		_check(false, "D3 前置：存档可解析")
		return
	var d: Dictionary = parsed
	var rngd = d.get("rng", {})
	_check(rngd is Dictionary and (rngd as Dictionary).has("streams"), "D3 前置：新档含 rng.streams")
	if not (rngd is Dictionary):
		return
	(rngd as Dictionary).erase("streams")
	var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "\t"))
	f.close()
	_check(RUN_SAVE.load_run(_duel), "D3 缺随机流位置的旧档仍可读")
	await _frames(2)
	_check(RUN_SAVE.last_warning.contains("随机流位置"),
		"D3 旧档只打随机流回退提示（%s）" % RUN_SAVE.last_warning)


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


# 顶层字段原值（JSON：数字会读成 float，比较统一走 _cmp）。
func _saved_top(key: String):
	var parsed = JSON.parse_string(_read_save())
	if not (parsed is Dictionary):
		return null
	return (parsed as Dictionary).get(key, null)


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
