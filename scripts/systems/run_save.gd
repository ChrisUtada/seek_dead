extends RefCounted

# ============================================================================
# RunSave — 局内存档（单槽，只在房间之间）
#
# 体验单（2026-12-10）B 组：
# - 唯一槽位 user://run_save.json，与 lobby_data.json 分离（局内存档不得混入元进度）。
# - 存档点：进入任意房间之前（固定/营地/Boss），以及 ESC「保存并退出」在房间歇期手动保存。
#   手动保存的目标是下一房；跨幕首房前、章节头尚未出现时拒绝保存（否则读档会绕过幕间锻魂）。
#   战斗中不存档；不存在手动多槽 / 云存档 / 战斗内存档。
# - 读档恢复点 = 目标房之前：恢复玩家侧状态后直接 _start_room(room_index)，
#   不重放任何瞬时战斗状态（盘面/意图/护盾等由开房流程重新生成）。
# - 防重掷：参与房间/候选生成的随机流全部随存档保存 {seed, state}（run_setup 的 duty/special、
#   Draft、loot、节点状态机两条流），读档先设 seed 再设 state；另冻结技艺三张候选的 id 与顺序。
#   读档重打该房时奖励候选与首次进入逐项一致，不因读档刷新。旧档没有流位置时按种子重建并提示。
# - 版本不匹配：不崩溃，删除存档并返回过期提示；缺字段按默认值，多余字段忽略。
# - 本文件不做玩法换算、不读写 lobby_data、不消耗任何 RNG。
# ============================================================================

const SAVE_PATH := "user://run_save.json"
const SAVE_TMP_PATH := "user://run_save.json.tmp"
const SAVE_VERSION := 3
# 体验单（2026-12-10）：节点状态机（run_node_mode 打开时随档保存/恢复）。
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const DRAFT_COMPOSER = preload("res://scripts/reward/draft_composer.gd")

# 读档失败原因（UI 直接展示；空串 = 成功）。
static var last_error := ""
# 体验单（2026-12-10）A 组：旧档回退提示（无随机流位置时置位并 Debug.warn，测试据此核对）。
static var last_warning := ""


# 是否存在可读存档文件（不校验内容；版本问题在读档时给出提示）。
static func has_save() -> bool:
	return FileAccess.file_exists(SAVE_PATH)


# 删除存档（局末 / 放弃 / 过期）。文件不存在视为已清理。
static func clear_save() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(SAVE_PATH)
	if FileAccess.file_exists(SAVE_TMP_PATH):
		DirAccess.remove_absolute(SAVE_TMP_PATH)


# 手动保存是否可用：空串 = 可以；否则返回给玩家看的原因。
# 只有「房间之间的歇期」（上一房已结算、下一房尚未开始）允许手动保存；
# 战斗房内、战利品/成长结算中、营地/宝箱/事件房内都拒绝。
static func save_block_reason(ctrl) -> String:
	if ctrl == null:
		return "不在本局中"
	if ctrl.in_loadout:
		return "不在本局中"
	# 体验单（2026-12-11）B 组：节点模式下 ROOMS 逐步生成，首个岔路前 current_room 仍为空。
	if ctrl.run_nodes != null:
		if ctrl.ROOMS.is_empty() and int(ctrl.room_index) >= 0:
			return "不在本局中"
		if ctrl.run_nodes.is_reel_node() and not bool(ctrl.run_nodes.current_node().get("entered", false)):
			var rr = ctrl.run_nodes.route_reel
			if rr != null and String(rr.state) in ["spinning", "absorbing"]:
				return "转轮旋转中无法保存"
			if ctrl._chapter_pending_next_idx >= 0 and not _sanctuary_boon_satisfied(ctrl):
				return "进入新一幕前请先确认章节头（幕间锻魂），暂时无法保存"
			if ctrl.room_flow != null and ctrl.room_flow.post_battle_active:
				return "结算中无法保存"
			return ""
		if ctrl.current_room != null:
			var nk := String(ctrl.current_room.kind)
			if nk in ["camp", "chest", "event"]:
				return "营地/特殊房内无法保存"
		if not ctrl.in_interroom:
			return "战斗中无法保存"
		if ctrl.room_flow != null and ctrl.room_flow.post_battle_active:
			return "结算中无法保存"
		if ctrl._chapter_pending_next_idx >= 0 and not _sanctuary_boon_satisfied(ctrl):
			return "进入新一幕前请先确认章节头（幕间锻魂），暂时无法保存"
		return ""
	if ctrl.ROOMS.is_empty() or ctrl.current_room == null:
		return "不在本局中"
	var kind := String(ctrl.current_room.kind)
	if kind in ["camp", "chest", "event"]:
		return "营地/特殊房内无法保存"
	if not ctrl.in_interroom:
		if kind in ["normal", "elite", "boss"]:
			return "战斗中无法保存"
		return "房间内无法保存"
	if ctrl.room_flow != null and ctrl.room_flow.post_battle_active:
		return "结算中无法保存"
	# Sprint 7A：圣所打开但未选锻魂时仍禁存；选完后可安全保存
	if ctrl._chapter_intro != null and ctrl._chapter_intro.visible and not ctrl._chapter_intro.is_boon_satisfied():
		return "请先选择本幕幕间锻魂后再保存"
	# 跨幕首房前：章节头（幕间锻魂）尚未出现时不允许手动存档。
	# 档案只记「目标房之前」，不含章节头的待办；此时若把目标写成新一幕首房，
	# 读档会直接从 _start_room 进房，绕过「未选锻魂不可进房」。
	var next_idx: int = int(ctrl.room_index) + 1
	if next_idx > 0 and next_idx < ctrl.ROOMS.size():
		var nr: RoomData = ctrl.ROOMS[next_idx]
		var nact: int = int(nr.act)
		if nact >= 2 and nact > int(ctrl.current_act) and not bool(nr.final_boss) \
				and not ctrl._chapter_shown_acts.has(nact):
			return "进入新一幕前请先确认章节头（幕间锻魂），暂时无法保存"
	return ""


static func _sanctuary_boon_satisfied(ctrl) -> bool:
	return ctrl != null and ctrl._chapter_intro != null and bool(ctrl._chapter_intro.visible) \
		and bool(ctrl._chapter_intro.is_boon_satisfied())


# 判定统一走 save_block_reason：空串 = 可以保存，否则是给玩家看的原因。
# 存档点：写入「即将进入 target_room_index 之前」的玩家侧状态。
# target_room_index < 0 时取当前 room_index（_start_room 进房前调用）。
# 返回是否写入成功；失败只打日志，不中断流程。
static func save_run(ctrl, target_room_index: int = -1) -> bool:
	if ctrl == null:
		return false
	var node_mode: bool = ctrl.run_nodes != null
	if node_mode:
		# B 组：节点模式的目标是「最近一间已生成房」；首个岔路选择前为 -1（尚无房）。
		if ctrl.ROOMS.is_empty() and int(ctrl.room_index) >= 0:
			return false
	else:
		if ctrl.ROOMS.is_empty():
			return false
	var target: int = target_room_index if target_room_index >= 0 else int(ctrl.room_index)
	if node_mode:
		if target < -1 or target >= ctrl.ROOMS.size():
			return false
	else:
		if target < 0 or target >= ctrl.ROOMS.size():
			return false
	var data := _build(ctrl, target)
	var text := _encode(data)
	var f := FileAccess.open(SAVE_TMP_PATH, FileAccess.WRITE)
	if f == null:
		Debug.warn("RunSave: 无法打开临时存档 %s" % SAVE_TMP_PATH)
		return false
	f.store_string(text)
	f.close()
	# 先写临时文件再替换，避免写一半留下坏档。
	var err := DirAccess.rename_absolute(SAVE_TMP_PATH, SAVE_PATH)
	if err != OK:
		Debug.warn("RunSave: 存档替换失败（err=%d）" % err)
		DirAccess.remove_absolute(SAVE_TMP_PATH)
		return false
	return true


# 读档并恢复。成功后控制器已进入目标房（等价于「进房前一刻」），返回 true。
# 版本不匹配 / 文件损坏 / 目标房失效：删除存档并返回 false（last_error 给出原因）。
static func load_run(ctrl) -> bool:
	return new()._load_run(ctrl)


func _load_run(ctrl) -> bool:
	last_error = ""
	last_warning = ""
	if ctrl == null:
		last_error = "无法读取本局存档"
		return false
	if not FileAccess.file_exists(SAVE_PATH):
		last_error = "没有可继续的本局存档"
		return false
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		clear_save()
		last_error = "本局存档已过期，需重新开始"
		return false
	var text := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		clear_save()
		last_error = "本局存档已过期，需重新开始"
		return false
	var d: Dictionary = parsed
	if int(d.get("save_version", 0)) != SAVE_VERSION:
		clear_save()
		last_error = "本局存档已过期，需重新开始"
		return false
	var seed_v := int(d.get("run_seed", 0))
	var target := int(d.get("room_index", -1))
	var node_mode: bool = bool(ctrl.node_mode_enabled())
	if seed_v <= 0:
		clear_save()
		last_error = "本局存档已过期，需重新开始"
		return false
	if node_mode:
		# 节点模式：首个岔路选择前 room_index = -1（尚无已生成房）是合法存档点。
		if target < -1 or not (d.get("node_rooms", null) is Array):
			clear_save()
			last_error = "本局存档已过期，需重新开始"
			return false
	elif target < 0:
		clear_save()
		last_error = "本局存档已过期，需重新开始"
		return false

	# 1) 先放回整备勾选——reset_run_state 内的 mastery.reset_run() 要据此记录开局武器。
	_set_selection(ctrl, d)
	# 2) 清到新局基线（同时清掉上一局残留）；随后覆盖本局种子与状态。
	ctrl._reset_run_state()
	ctrl.shop_run_seed = seed_v
	if ctrl._reward_system != null and ctrl._reward_system._draft_composer != null:
		ctrl._reward_system._draft_composer.reseed_from_run(seed_v)
	# 3) 重建房序列：节点模式按存档里的房描述原样重建（不重掷、不再 _build_run）；
	#    关闭开关时沿用同一 run_seed 重建（特殊房内容/职责抽怪均为确定性派生）。
	if node_mode:
		_restore_rooms(ctrl, d.get("node_rooms", []))
	else:
		ctrl.ROOMS = ctrl._build_run()
	if target >= ctrl.ROOMS.size():
		clear_save()
		last_error = "本局存档已过期，需重新开始"
		return false
	# 段 3：线性事件房实例写回（节点模式走 node_rooms，不动）。
	_restore_linear_events(ctrl, d, target, node_mode)

	# 3b) A 组：随机流位置必须在房序列重建之后恢复（build_run 会从种子重新播种）。
	#     旧档没有 streams/state → 按种子重建，只提示一次，不阻断读档。
	var reward: Dictionary = d.get("rng", {}) if d.get("rng", {}) is Dictionary else {}
	if not _restore_rng_streams(ctrl, reward):
		last_warning = "本档不含随机流位置，未来路径可能与未中断局不同"
		Debug.warn(last_warning)

	# 4) 玩家侧状态。
	ctrl.player_hp_max = maxi(1, int(d.get("hp_max", ctrl.player_hp_max)))
	ctrl.player_hp = clampi(int(d.get("hp", ctrl.player_hp_max)), 0, ctrl.player_hp_max)
	ctrl.gold = int(d.get("gold", ctrl.gold))
	ctrl.room_index = target
	ctrl.current_room = ctrl.ROOMS[target] if target >= 0 and target < ctrl.ROOMS.size() else null
	if node_mode:
		ctrl.current_act = maxi(1, int(d.get("act", 1)))
	else:
		ctrl.current_act = int((ctrl.ROOMS[target] as RoomData).act)
	ctrl.battles_fought = maxi(0, int(d.get("battles_fought", 0)))
	ctrl.in_interroom = false
	ctrl._chapter_pending_next_idx = -1

	# E2（2026-12-10）：节点模式随档恢复——候选原样放回，不重新生成。
	# 开关关闭时忽略 nodes（旧档/现役档照常读）；开关打开但没有 nodes → 视为不可兼容的旧档。
	if node_mode:
		var nd = d.get("nodes", null)
		if not (nd is Dictionary):
			clear_save()
			last_error = "本局存档已过期，需重新开始"
			return false
		ctrl.run_nodes = RUN_NODES.new(ctrl)
		var fc = d.get("pending_candidates", [])
		ctrl.run_nodes.from_dict(nd, fc if fc is Array else [])
		ctrl.current_act = maxi(1, int(ctrl.run_nodes.act))

	var loadout: Dictionary = d.get("loadout", {}) if d.get("loadout", {}) is Dictionary else {}
	_restore_belt(ctrl, loadout.get("consumables", []))

	# 5) 本局加成层（随机流已在 3b 恢复）。
	if ctrl._reward_system != null:
		var rs = ctrl._reward_system
		rs.run_power_bonus = int(d.get("run_power_bonus", 0))
		rs.run_shield_next = int(d.get("run_shield_next", 0))
		if rs._draft_composer != null:
			rs._draft_composer.paid_rerolls_used = 0
			rs._draft_composer.paid_reroll_base_discount = 0
			rs._draft_composer.reset_reroll_state()

	# 6) 熟练 / 铭印 / 锻魂账本。
	_restore_mastery(ctrl, d)
	_restore_boons(ctrl, d)

	# 6b) B 组：技艺三张冻结按 id 原序放回，不调用 roll_choices（读档不重抽）。
	# A 组（2026-12-11）：最终展示的那一张也按 id 放回；铭印候选集与最终选择一并放回。
	if ctrl.growth != null:
		ctrl.growth.restore_pending_perk_choices(d.get("pending_perk_choices", []))
		ctrl.growth.restore_pending_perk_pick(d.get("pending_perk_pick", ""))
	if ctrl._post_battle != null:
		ctrl._post_battle.restore_imprint_freeze(
			d.get("pending_imprint_choices", {}), d.get("pending_imprint_pick", {}))

	# 7) 回路（本局仓库/已装备；跨局持久化由 lobby 另行负责，这里只恢复本局运行态）。
	var circuit: Dictionary = d.get("circuit", {}) if d.get("circuit", {}) is Dictionary else {}
	if ctrl.circuit_system != null:
		ctrl.circuit_system.inventory.assign(_str_array(circuit.get("inventory", [])))
		ctrl.circuit_system.equipped.assign(_str_array(circuit.get("equipped", [])))
		ctrl.circuit_system.levels.clear()
		var c_lv: Dictionary = circuit.get("levels", {}) if circuit.get("levels", {}) is Dictionary else {}
		for k in c_lv:
			var cid := String(k)
			if ctrl.circuit_system.DEFINITIONS.has(cid):
				ctrl.circuit_system.levels[cid] = clampi(int(c_lv[k]), 1, 2)

	# 8) 其余跨房状态（extras）。
	var ex: Dictionary = d.get("extras", {}) if d.get("extras", {}) is Dictionary else {}
	_restore_extras(ctrl, ex)

	# 9) 进房前的清场收口（与 full_reset 末尾一致，但不重复抽房）。
	if ctrl._journal != null:
		ctrl._journal.start_run()
	ctrl.hud._hide_loadout_screen()
	ctrl.game_state = DuelController.FlowState.PLAYING
	ctrl._run_save_loading = true
	var san_d: Dictionary = d.get("sanctuary", {}) if d.get("sanctuary", {}) is Dictionary else {}
	if ctrl.run_nodes != null:
		ctrl._node_resume_after_load()   # B 组：岔路未选回歇期三选一；否则重进目标房
	else:
		var boot_idx: int = target
		if bool(san_d.get("active", false)):
			boot_idx = clampi(int(san_d.get("room_before", target)), 0, ctrl.ROOMS.size() - 1)
		ctrl._start_room(boot_idx)
	ctrl._run_save_loading = false
	if bool(san_d.get("active", false)) and ctrl._chapter_intro != null:
		_restore_sanctuary_scene(ctrl, san_d)
	# 2026-12-13 单槽：旧档多余遗物只保留第一件；pending 二选一恢复（不自动替换）。
	if ctrl._reward_system != null:
		ctrl._reward_system.restore_pending_boss_relic_choice()
	# 入口护盾：开房流程会重算护符/技艺盾，但上一房「下一房护盾」已被消费；
	# 以存档里的入口护盾为准放回，保证重打该房时起步状态与首次一致。
	ctrl.player_shield = maxi(0, int(ex.get("player_shield", ctrl.player_shield)))
	ctrl.hud._refresh_meta()
	ctrl.hud._refresh_p1_ui()
	ctrl.invalidate_state()
	return true


# ---------------------------------------------------------------------------
# 序列化
# ---------------------------------------------------------------------------

static func _sanctuary_state(ctrl) -> Dictionary:
	var ci = ctrl._chapter_intro
	if ci == null or not bool(ci.visible) or not ci.has_method("sanctuary_act"):
		return {"active": false}
	var offers: Array = []
	if ctrl._shop_system != null:
		for o in ctrl._shop_system.shop_offers:
			offers.append((o as Dictionary).duplicate(true))
	return {
		"active": true,
		"act": int(ci.sanctuary_act()),
		"room_before": int(ctrl.room_index),
		"pending_next_idx": int(ctrl._chapter_pending_next_idx),
		"shop_offers": offers,
		"reroll_used": int(ctrl._shop_system.reroll_used) if ctrl._shop_system != null else 0,
	}


static func _build(ctrl, target: int) -> Dictionary:
	var loadout := {
		"weapons": _str_array(ctrl.selected_loadout),
		"skills": _str_array(ctrl.selected_skills),
		"charms": _str_array(ctrl.selected_charms),
		"consumables": _belt(ctrl),
	}
	var mastery: Dictionary = ctrl.mastery.mastery.duplicate() if ctrl.mastery != null else {}
	var imprints: Dictionary = _prune_imprints(ctrl.mastery.imprints) if ctrl.mastery != null else {}
	var choices := {}
	for a in ctrl.growth.boon_choices:
		choices[str(int(a))] = String(ctrl.growth.boon_choices[a])
	var granted: Array = []
	for a in ctrl.growth.granted_acts:
		granted.append(int(a))
	granted.sort()
	var circuit := {
		"inventory": _str_array(ctrl.circuit_system.inventory) if ctrl.circuit_system != null else [],
		"equipped": _str_array(ctrl.circuit_system.equipped) if ctrl.circuit_system != null else [],
		"levels": _int_dict(ctrl.circuit_system.levels) if ctrl.circuit_system != null else {},
	}
	var rs = ctrl._reward_system
	var rng := {
		"shop_seed": int(ctrl.shop_run_seed),
		"duty_seed": int(ctrl.shop_run_seed) ^ 0x0D07,
		"special_seed": int(ctrl.shop_run_seed) ^ 0x5A17,
		"draft_state": "",
		"loot_seed": 0,
		"loot_state": "",
		# A 组：每个房间/候选用随机流的 {seed, state}。state 存十进制字符串：
		# Godot JSON 解析为 double，64 位 state 直接存数字会丢精度（沿用 draft_state/loot_state 的既有做法）。
		"streams": {},
	}
	var streams := {}
	var rsu = ctrl.run_setup
	if rsu != null:
		streams["duty"] = _stream(rsu.duty_rng, int(ctrl.shop_run_seed) ^ 0x0D07)
		streams["special"] = _stream(rsu.special_rng, int(ctrl.shop_run_seed) ^ 0x5A17)
	if rs != null and rs._draft_composer != null:
		rng["draft_state"] = str(rs._draft_composer._rng.state)
		streams["draft"] = _stream(rs._draft_composer._rng,
			DRAFT_COMPOSER.derive_run_seed(int(ctrl.shop_run_seed)))
	if rs != null and rs._loot != null:
		rng["loot_seed"] = int(rs._loot.seed_value())
		rng["loot_state"] = str(rs._loot._rng.state)
		streams["loot"] = _stream(rs._loot._rng, int(rs._loot.seed_value()))
	rng["streams"] = streams
	# 体验单（2026-12-10）E 组：节点状态与当前岔路冻结候选。
	# 关闭 run_node_mode 时 run_nodes 为 null → nodes 落 null、候选为空（旧档语义不变）。
	var nodes_state = null
	var pending_candidates: Array = []
	if ctrl.run_nodes != null:
		nodes_state = ctrl.run_nodes.to_dict()
		pending_candidates = ctrl.run_nodes.pending_candidates()
	# A 组（2026-12-11）：成长位最终展示的那一张 / 铭印候选集与最终选择，随档冻结。
	var pending_imprint_choices := {}
	var pending_imprint_pick := {}
	if ctrl._post_battle != null:
		for k in ctrl._post_battle.pending_imprint_choices:
			pending_imprint_choices[String(k)] = _str_array(ctrl._post_battle.pending_imprint_choices[k])
		for k in ctrl._post_battle.pending_imprint_pick:
			pending_imprint_pick[String(k)] = String(ctrl._post_battle.pending_imprint_pick[k])
	var node_mode: bool = ctrl.run_nodes != null
	var target_act := 1
	if target >= 0 and target < ctrl.ROOMS.size():
		target_act = int((ctrl.ROOMS[target] as RoomData).act)
	elif node_mode:
		target_act = maxi(1, int(ctrl.run_nodes.act))
	return {
		"save_version": SAVE_VERSION,
		"run_seed": int(ctrl.shop_run_seed),
		"act": target_act,
		"room_index": int(target),
		"node_index": int(target),
		# B 组：节点模式下 ROOMS 是逐步生成的，读档按这份房描述重建（与 run_nodes 状态互为校验）。
		"node_mode": node_mode,
		"node_rooms": _rooms_state(ctrl) if node_mode else [],
		"hp": int(ctrl.player_hp),
		"hp_max": int(ctrl.player_hp_max),
		"gold": int(ctrl.gold),
		"loadout": loadout,
		"run_power_bonus": int(rs.run_power_bonus) if rs != null else 0,
		"run_shield_next": int(rs.run_shield_next) if rs != null else 0,
		"mastery": _int_dict(mastery),
		"imprints": imprints,
		"boons": {"choices": choices, "granted": granted},
		"sanctuary": _sanctuary_state(ctrl),
		"battles_fought": int(ctrl.battles_fought),

		# 本单占位：局内 Journal 是诊断产物（导出包才落盘），不参与读档；奖励队列本单不跨房保存。
		"journal": {},
		"circuit": circuit,
		"pending_reward": null,
		"pending_candidates": pending_candidates,
		# B 组：技艺三张候选（id，按展示顺序）。生成时冻结，随档保存。
		"pending_perk_choices": _str_array(ctrl.growth.pending_perk_choices) if ctrl.growth != null else [],
		# A 组：成长位最终展示的那一张 / 铭印候选集与最终选择。
		"pending_perk_pick": String(ctrl.growth.pending_perk_pick) if ctrl.growth != null else "",
		"pending_imprint_choices": pending_imprint_choices,
		"pending_imprint_pick": pending_imprint_pick,
		# 段 3：线性模式事件记账 + 当前事件房冻结实例（进入时冻结，读档不重掷）。
		"linear_events_used": _str_array(ctrl._linear_events_used),
		"linear_event": _linear_event_state(ctrl, target, node_mode),
		"nodes": nodes_state,
		"rng": rng,
		"extras": _extras(ctrl),
	}


static func _extras(ctrl) -> Dictionary:
	var trim := {}
	if ctrl._trim != null:
		trim = {"trimmed": ctrl._trim.trimmed.duplicate(), "granted": int(ctrl._trim.granted), "used": int(ctrl._trim.used)}
	var shop := {}
	if ctrl._shop_system != null:
		shop = {
			"paid_price": ctrl._shop_system.paid_price.duplicate(),
			"reroll_used": int(ctrl._shop_system.reroll_used),
			"quota_act": int(ctrl._shop_system.quota_act),
			"quota_room": int(ctrl._shop_system.quota_room),
			"quota_room_start": int(ctrl._shop_system.quota_room_start),
			"weapon_quota_used": int(ctrl._shop_system.weapon_quota_used),
		}
	var rs = ctrl._reward_system
	var pity := {}
	var elite_acts: Array = []
	if rs != null:
		pity = {
			"rooms": int(rs.skill_pity_rooms),
			"satisfied": bool(rs.skill_offer_guarantee_satisfied),
			"force_this_room": bool(rs._force_skill_this_room),
		}
		elite_acts.assign(rs.elite_counter_offered_acts)
	var mastery_owed: Array = []
	var mastery_start := {}
	if ctrl.mastery != null:
		mastery_owed.assign(ctrl.mastery.owed)
		mastery_start = ctrl.mastery._start_paths.duplicate()
	var banners := {}
	for a in ctrl._boon_banner_acts:
		banners[str(int(a))] = true
	var chapters := {}
	for a in ctrl._chapter_shown_acts:
		chapters[str(int(a))] = true
	return {
		"growth_perks": _str_array(ctrl.growth.perk_ids),
		"weapon_slots": ctrl.weapon_slots.snapshot() if ctrl.weapon_slots != null else [],
		"run_symbol_bonus": _int_dict(rs.run_symbol_bonus) if rs != null else {},
		"edge_polish_stacks": int(rs.edge_polish_stacks) if rs != null else 0,
		"triple_tempo_pending": bool(ctrl.triple_tempo_pending),
		"run_relics": _str_array(ctrl.run_relics),
		"pending_boss_relic": String(ctrl.pending_boss_relic),
		"element_affinity": _int_dict(ctrl.element_affinity),
		"pattern_param_overrides": _deep(ctrl.pattern_param_overrides),
		"reel_controls": _deep(ctrl.reel_controls),
		"symbol_effect_overrides": _deep(ctrl.symbol_effect_overrides),
		"run_weapon_inventory": _str_array(ctrl.run_weapon_inventory),
		"selected_consumables": _str_array(ctrl.selected_consumables),
		"slot_caps": {"weapon": int(ctrl.loadout_max), "skill": int(ctrl.skill_max), "charm": int(ctrl.charm_max)},
		"trim": trim,
		"shop": shop,
		"skill_pity": pity,
		"elite_counter_offered_acts": elite_acts,
		"mastery_owed": _str_array(mastery_owed),
		"mastery_start_paths": mastery_start,
		"boon_banner_acts": banners,
		"chapter_shown_acts": chapters,
		"free_spin_budget": int(ctrl.free_spin_budget),
		# 该房入口的护盾（含上一房「下一房护盾」与护符/技艺开局盾）。读档后原样放回，
		# 避免重打该房时护盾被重复计算或丢失。
		"player_shield": int(ctrl.player_shield),
	}


# 段 3：线性模式不保存整份 node_rooms，只保存「当前事件房」的冻结实例。
# 读取时按 index 写回 build_run 重建的占位房；缺失的旧档标记为 legacy（只允许放弃）。
static func _linear_event_state(ctrl, target: int, node_mode: bool) -> Dictionary:
	if node_mode or target < 0 or target >= ctrl.ROOMS.size():
		return {}
	var r: RoomData = ctrl.ROOMS[target]
	if r == null or String(r.kind) != "event":
		return {}
	return {"idx": target, "params": (r.gimmick_params as Dictionary).duplicate(true)}


static func _restore_linear_events(ctrl, d: Dictionary, target: int, node_mode: bool) -> void:
	ctrl._linear_events_used = _str_array(d.get("linear_events_used", []))
	if node_mode:
		return
	if target < 0 or target >= ctrl.ROOMS.size():
		return
	var r: RoomData = ctrl.ROOMS[target]
	if r == null or String(r.kind) != "event":
		return
	var le = d.get("linear_event", null)
	if le is Dictionary and int((le as Dictionary).get("idx", -1)) == target \
			and (le as Dictionary).get("params", null) is Dictionary:
		r.gimmick_params = ((le as Dictionary)["params"] as Dictionary).duplicate(true)
	else:
		# 旧档停在旧事件：没有冻结实例可恢复，只给放弃入口（不补发、不迁移）。
		r.gimmick_params = {"special_kind": "event", "id": "legacy", "pending": false,
			"legacy": true, "options": [], "empty": true, "settled": false}


# 体验单（2026-12-11）B 组：节点模式 ROOMS 逐步生成，存档只存「房描述」，
# 读档据此原样重建（战斗房按资源路径，营地/特殊/商店按冻结参数内存构造）。
static func _rooms_state(ctrl) -> Array:
	var out: Array = []
	for r in ctrl.ROOMS:
		out.append(_room_state(r))
	return out


static func _room_state(r: RoomData) -> Dictionary:
	var kind := String(r.kind)
	var e := {
		"kind": kind,
		"act": int(r.act),
		"path": String(r.resource_path) if kind in ["normal", "elite", "boss"] else "",
		"params": (r.gimmick_params as Dictionary).duplicate(true),
		"final_boss": bool(r.final_boss),
		"node_index": int(r.node_index),
	}
	return e


static func _restore_rooms(ctrl, raw) -> void:
	ctrl.ROOMS.clear()
	if not (raw is Array):
		return
	for e in raw:
		if not (e is Dictionary):
			continue
		var r: RoomData = _room_from_state(ctrl, e)
		if r != null:
			ctrl.ROOMS.append(r)


static func _room_from_state(ctrl, e: Dictionary) -> RoomData:
	var kind := String(e.get("kind", ""))
	var act := maxi(1, int(e.get("act", 1)))
	var path := String(e.get("path", ""))
	var params = e.get("params", {})
	if kind in ["normal", "elite", "boss"]:
		if path == "" or not ResourceLoader.exists(path):
			return null
		var rb := load(path) as RoomData
		if rb != null:
			rb.node_index = int(e.get("node_index", -1))
		return rb
	if kind == "camp":
		return ctrl.run_setup.make_camp_room(act)
	if kind == "shop":
		var offers = (params as Dictionary).get("offers", []) if params is Dictionary else []
		return ctrl.run_setup.make_shop_room(act, offers if offers is Array else [])
	if kind == "chest" or kind == "event":
		var r := RoomData.new()
		r.name = "宝箱" if kind == "chest" else "事件"
		r.kind = kind
		r.act = act
		r.gimmick_params = (params as Dictionary).duplicate(true) if params is Dictionary else {}
		r.mechanic_summary = "特殊房（进入时揭示内容）"
		return r
	return null


static func _belt(ctrl) -> Array:
	var out: Array = []
	for slot in ctrl.consumable_slots:
		out.append({
			"path": String(slot.get("path", "")),
			"charges": int(slot.get("charges", 0)),
			"uid": String(slot.get("uid", "")),
		})
	return out


static func _str_array(values) -> Array:
	var out: Array = []
	if values is Array:
		for v in values:
			out.append(String(v))
	return out


static func _int_dict(values) -> Dictionary:
	var out := {}
	if values is Dictionary:
		for k in values:
			out[String(k)] = int(values[k])
	return out


static func _deep(values) -> Dictionary:
	if values is Dictionary:
		return (values as Dictionary).duplicate(true)
	return {}


# 只保留「有实际铭印」的武器条目：HUD/tooltip 的只读查询会经 _imprint_of 生成空账本，
# 这些空条目不应进存档（否则 save→load→save 会凭空多出条目）。
static func _prune_imprints(values) -> Dictionary:
	var out := {}
	if not (values is Dictionary):
		return out
	for path in values:
		var im = values[path]
		if not (im is Dictionary):
			continue
		var n: int = int(im.get("forge", 0)) + int(im.get("calibrate", 0)) + int(im.get("tyrant", 0))
		var tune = im.get("tune", {})
		if tune is Dictionary:
			for k in tune:
				n += int(tune[k])
		if n > 0:
			out[String(path)] = (im as Dictionary).duplicate(true)
	return out


# JSON 解析把整数读成 float；铭印这类纯计数字典在恢复时统一回 int，
# 保证 save→load→save 的文本不出现 0 → 0.0 的漂移。
static func _int_tree(values):
	if values is Dictionary:
		var out := {}
		for k in values:
			out[String(k)] = _int_tree(values[k])
		return out
	if values is Array:
		var arr: Array = []
		for v in values:
			arr.append(_int_tree(v))
		return arr
	if values is float and is_equal_approx(values, round(values)):
		return int(round(values))
	return values


# ---------------------------------------------------------------------------
# 反序列化
# ---------------------------------------------------------------------------

func _set_selection(ctrl, d: Dictionary) -> void:
	var loadout: Dictionary = d.get("loadout", {}) if d.get("loadout", {}) is Dictionary else {}
	var belt: Array = loadout.get("consumables", []) if loadout.get("consumables", []) is Array else []
	var cons: Array = []
	for e in belt:
		if e is Dictionary and String(e.get("path", "")) != "":
			cons.append(String(e.get("path")))
	var ex: Dictionary = d.get("extras", {}) if d.get("extras", {}) is Dictionary else {}
	ctrl.selected_loadout.assign(_str_array(loadout.get("weapons", [])))
	ctrl.selected_skills.assign(_str_array(loadout.get("skills", [])))
	ctrl.selected_charms.assign(_str_array(loadout.get("charms", [])))
	ctrl.selected_consumables.assign(_str_array(ex.get("selected_consumables", cons)))


func _restore_belt(ctrl, belt) -> void:
	ctrl.consumable_slots.clear()
	var max_uid := 0
	if belt is Array:
		for e in belt:
			if not (e is Dictionary):
				continue
			var uid := String(e.get("uid", ""))
			var path := String(e.get("path", ""))
			if path == "":
				continue
			var cd: Resource = load(path)
			var item_id: String = String(cd.item_id) if cd != null else path.get_file().get_basename()
			var charges := int(e.get("charges", 0))
			if uid == "":
				max_uid += 1
				uid = "c%d" % max_uid
			ctrl.consumable_slots.append({"path": path, "item_id": item_id, "charges": charges, "uid": uid})
			var n := uid.trim_prefix("c")
			if n.is_valid_int():
				max_uid = maxi(max_uid, int(n))
	ctrl._consumable_uid = max_uid


# 体验单（2026-12-10）A 组：随机流序列化辅助。
# state 存十进制字符串（JSON double 丢 64 位精度）；seed 存 int。
static func _stream(rng, seed_v: int) -> Dictionary:
	var st := ""
	if rng is RandomNumberGenerator:
		st = str((rng as RandomNumberGenerator).state)
	return {"seed": int(seed_v), "state": st}


# 先设 seed 再设 state。返回实际种子；state 缺失/非法返回 -1（= 旧档回退，调用方据此提示）。
static func _restore_stream(rng, d, fallback_seed: int) -> int:
	if not (rng is RandomNumberGenerator):
		return -1
	var r: RandomNumberGenerator = rng
	var seed_v := maxi(1, fallback_seed)
	if d is Dictionary and int((d as Dictionary).get("seed", 0)) > 0:
		seed_v = int((d as Dictionary).get("seed", fallback_seed))
	r.seed = seed_v
	var st := ""
	if d is Dictionary:
		st = String((d as Dictionary).get("state", ""))
	if not st.is_valid_int():
		return -1
	r.state = int(st)
	return seed_v


# 恢复所有房生成/候选生成流；全部有 state 才返回 true。
# 旧档（无 streams）走各流的既有 legacy 字段（draft_state / loot_seed+loot_state）或按种子重建。
func _restore_rng_streams(ctrl, rng: Dictionary) -> bool:
	var streams = rng.get("streams", {})
	var has_streams: bool = streams is Dictionary and not (streams as Dictionary).is_empty()
	var all_ok := has_streams
	var run_seed := int(ctrl.shop_run_seed)
	if ctrl.run_setup != null:
		var d_duty = (streams as Dictionary).get("duty", null) if has_streams else null
		if _restore_stream(ctrl.run_setup.duty_rng, d_duty, run_seed ^ 0x0D07) <= 0:
			all_ok = false
		var d_sp = (streams as Dictionary).get("special", null) if has_streams else null
		if _restore_stream(ctrl.run_setup.special_rng, d_sp, run_seed ^ 0x5A17) <= 0:
			all_ok = false
	var rs = ctrl._reward_system
	if rs != null and rs._draft_composer != null:
		var draft_seed: int = DRAFT_COMPOSER.derive_run_seed(run_seed)
		var d_draft = (streams as Dictionary).get("draft", null) if has_streams else null
		if _restore_stream(rs._draft_composer._rng, d_draft, draft_seed) <= 0:
			var st := String(rng.get("draft_state", ""))
			if st.is_valid_int():
				rs._draft_composer._rng.seed = draft_seed
				rs._draft_composer._rng.state = int(st)
			else:
				all_ok = false
	if rs != null and rs._loot != null:
		var loot_seed := maxi(1, int(rng.get("loot_seed", 0)))
		var d_loot = (streams as Dictionary).get("loot", null) if has_streams else null
		var used := _restore_stream(rs._loot._rng, d_loot, loot_seed)
		if used > 0:
			rs._loot._seed = used
		else:
			var st2 := String(rng.get("loot_state", ""))
			if int(rng.get("loot_seed", 0)) > 0 and st2.is_valid_int():
				rs._loot._seed = int(rng.get("loot_seed", 0))
				rs._loot._rng.seed = rs._loot._seed
				rs._loot._rng.state = int(st2)
			else:
				all_ok = false
	return all_ok


func _restore_mastery(ctrl, d: Dictionary) -> void:
	if ctrl.mastery == null:
		return
	ctrl.mastery.mastery.clear()
	var m: Dictionary = d.get("mastery", {}) if d.get("mastery", {}) is Dictionary else {}
	for k in m:
		ctrl.mastery.mastery[String(k)] = int(m[k])
	ctrl.mastery.imprints.clear()
	var imp: Dictionary = d.get("imprints", {}) if d.get("imprints", {}) is Dictionary else {}
	for k in imp:
		var v = imp[k]
		ctrl.mastery.imprints[String(k)] = _int_tree(v) if v is Dictionary else {}
	var ex: Dictionary = d.get("extras", {}) if d.get("extras", {}) is Dictionary else {}
	ctrl.mastery.owed.assign(_str_array(ex.get("mastery_owed", [])))
	ctrl.mastery._start_paths.clear()
	var st: Dictionary = ex.get("mastery_start_paths", {}) if ex.get("mastery_start_paths", {}) is Dictionary else {}
	for k in st:
		ctrl.mastery._start_paths[String(k)] = true
	ctrl.mastery.reset_room()


func _restore_boons(ctrl, d: Dictionary) -> void:
	if ctrl.growth == null:
		return
	var b: Dictionary = d.get("boons", {}) if d.get("boons", {}) is Dictionary else {}
	ctrl.growth.deserialize(b)
	if ctrl._reward_system != null and ctrl._reward_system._draft_composer != null:
		var dc = ctrl._reward_system._draft_composer
		dc.paid_reroll_base_discount = ctrl.growth.boon_reroll_discount()
		dc.paid_reroll_cost = dc.base_paid_reroll_cost() + 5 * dc.paid_rerolls_used


static func _restore_sanctuary_scene(ctrl, san_d: Dictionary) -> void:
	var san_act: int = int(san_d.get("act", 2))
	if ctrl._shop_system != null:
		var restored_offers: Array[Dictionary] = []
		var raw_offers = san_d.get("shop_offers", [])
		if raw_offers is Array:
			for o in raw_offers:
				if o is Dictionary and String((o as Dictionary).get("path", "")) != "":
					restored_offers.append((o as Dictionary).duplicate(true))
		ctrl._shop_system.shop_offers = restored_offers
		ctrl._shop_system.reroll_used = int(san_d.get("reroll_used", 0))
	ctrl.in_interroom = true
	if ctrl.run_nodes != null:
		ctrl._chapter_pending_next_idx = maxi(0, int(ctrl.room_index) + 1)
	else:
		ctrl._chapter_pending_next_idx = clampi(int(san_d.get("pending_next_idx", int(ctrl.room_index) + 1)), 0, maxi(0, ctrl.ROOMS.size() - 1))
	ctrl._chapter_shown_acts[san_act] = true
	ctrl.hud.hide_shop_screen()
	ctrl._chapter_intro.controller = ctrl
	ctrl._chapter_intro.restore_sanctuary_view(ctrl.chapter_intro_data(san_act))


func _restore_extras(ctrl, ex: Dictionary) -> void:
	if ctrl.growth != null:
		ctrl.growth.perk_ids.assign(_str_array(ex.get("growth_perks", [])))
	if ctrl.weapon_slots != null:
		var slots = ex.get("weapon_slots", [])
		if slots is Array and slots.size() > 0:
			ctrl.weapon_slots._slots.clear()
			for s in slots:
				var row := {"forge": 0, "calibrate": 0, "tyrant": 0}
				if s is Dictionary:
					for k in row:
						row[k] = int(s.get(k, 0))
				ctrl.weapon_slots._slots.append(row)
	var rs = ctrl._reward_system
	if rs != null:
		rs.run_symbol_bonus.clear()
		var sb: Dictionary = ex.get("run_symbol_bonus", {}) if ex.get("run_symbol_bonus", {}) is Dictionary else {}
		for k in sb:
			rs.run_symbol_bonus[String(k)] = int(sb[k])
		rs.skill_pity_rooms = 0
		rs.skill_offer_guarantee_satisfied = false
		rs._force_skill_this_room = false
		var pity: Dictionary = ex.get("skill_pity", {}) if ex.get("skill_pity", {}) is Dictionary else {}
		rs.skill_pity_rooms = int(pity.get("rooms", 0))
		rs.skill_offer_guarantee_satisfied = bool(pity.get("satisfied", false))
		rs._force_skill_this_room = bool(pity.get("force_this_room", false))
		rs.elite_counter_offered_acts.clear()
		for a in ex.get("elite_counter_offered_acts", []):
			rs.elite_counter_offered_acts.append(int(a))
		rs.edge_polish_stacks = int(ex.get("edge_polish_stacks", 0))
	ctrl.triple_tempo_pending = bool(ex.get("triple_tempo_pending", false))
	ctrl.run_relics.assign(_str_array(ex.get("run_relics", [])))
	ctrl.pending_boss_relic = String(ex.get("pending_boss_relic", ""))
	ctrl.run_weapon_inventory.assign(_str_array(ex.get("run_weapon_inventory", [])))
	ctrl.element_affinity.clear()
	var ea: Dictionary = ex.get("element_affinity", {}) if ex.get("element_affinity", {}) is Dictionary else {}
	for k in ea:
		ctrl.element_affinity[String(k)] = int(ea[k])
	_apply_deep(ctrl.pattern_param_overrides, ex.get("pattern_param_overrides", {}))
	_apply_deep(ctrl.reel_controls, ex.get("reel_controls", {}))
	_apply_deep(ctrl.symbol_effect_overrides, ex.get("symbol_effect_overrides", {}))
	if ctrl._trim != null:
		var trim: Dictionary = ex.get("trim", {}) if ex.get("trim", {}) is Dictionary else {}
		ctrl._trim.trimmed.clear()
		var t: Dictionary = trim.get("trimmed", {}) if trim.get("trimmed", {}) is Dictionary else {}
		for k in t:
			ctrl._trim.trimmed[String(k)] = int(t[k])
		ctrl._trim.granted = int(trim.get("granted", 0))
		ctrl._trim.used = int(trim.get("used", 0))
	if ctrl._shop_system != null:
		var shop: Dictionary = ex.get("shop", {}) if ex.get("shop", {}) is Dictionary else {}
		ctrl._shop_system.paid_price.clear()
		var pp: Dictionary = shop.get("paid_price", {}) if shop.get("paid_price", {}) is Dictionary else {}
		for k in pp:
			ctrl._shop_system.paid_price[String(k)] = int(pp[k])
		ctrl._shop_system.reroll_used = int(shop.get("reroll_used", 0))
		ctrl._shop_system.quota_act = int(shop.get("quota_act", -1))
		ctrl._shop_system.quota_room = int(shop.get("quota_room", -1))
		ctrl._shop_system.quota_room_start = int(shop.get("quota_room_start", 0))
		ctrl._shop_system.weapon_quota_used = int(shop.get("weapon_quota_used", 0))
	var caps: Dictionary = ex.get("slot_caps", {}) if ex.get("slot_caps", {}) is Dictionary else {}
	ctrl.loadout_max = int(caps.get("weapon", ctrl.loadout_max))
	ctrl.skill_max = int(caps.get("skill", ctrl.skill_max))
	ctrl.charm_max = int(caps.get("charm", ctrl.charm_max))
	ctrl.free_spin_budget = int(ex.get("free_spin_budget", ctrl.free_spin_budget))
	ctrl._boon_banner_acts.clear()
	var banners: Dictionary = ex.get("boon_banner_acts", {}) if ex.get("boon_banner_acts", {}) is Dictionary else {}
	for k in banners:
		ctrl._boon_banner_acts[int(k)] = true
	ctrl._chapter_shown_acts.clear()
	var chapters: Dictionary = ex.get("chapter_shown_acts", {}) if ex.get("chapter_shown_acts", {}) is Dictionary else {}
	for k in chapters:
		ctrl._chapter_shown_acts[int(k)] = true


static func _apply_deep(target: Dictionary, source) -> void:
	target.clear()
	if source is Dictionary:
		for k in source:
			var v = source[k]
			target[String(k)] = (v as Dictionary).duplicate(true) if v is Dictionary else v


# ---------------------------------------------------------------------------
# 编码：字典键排序，保证 save→load→save 逐字节一致
# ---------------------------------------------------------------------------

static func _encode(data: Dictionary) -> String:
	return JSON.stringify(_canon(data), "\t")


static func _canon(v):
	if v is Dictionary:
		var keys: Array[String] = []
		for k in v:
			keys.append(String(k))
		keys.sort()
		var out := {}
		for k in keys:
			out[k] = _canon((v as Dictionary).get(k))
		return out
	if v is Array:
		var arr: Array = []
		for e in v:
			arr.append(_canon(e))
		return arr
	return v
