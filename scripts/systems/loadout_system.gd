class_name LoadoutSystem
extends RefCounted

# T22：平衡常量收敛于 BalanceConfig（balance_config.tres）
const BALANCE = preload("res://resources/config/balance_config.tres")

# 整备勾选 / 槽位上限与成长 / 拥有池读取——从 duel_controller.gd 抽出。
#
# 由 controller 在 _ready 处实例化并注入：LoadoutSystem.new(ctrl)。
# 约定（与 docs/[已完成]duel_controller拆分方案B.md 步骤5一致，延续步骤1–4 的写法）：
# - 勾选状态 selected_loadout / selected_consumables / selected_charms / selected_skills 与槽位上限
#   loadout_max / skill_max / charm_max 仍由 controller 持有，本子系统经 _ctrl.xxx 读写（方案B §4 状态归属表）。
# - @export 常量（SLOT_INIT / CHARM_CAP / UNCAPPED / LOADOUT_MIN 等）留 controller，
#   本子系统动态读 _ctrl.xxx（RefCounted 无法在 Inspector 编辑）。
# - P2 架构还债（2026-08-24）推翻旧「战斗强耦合留 controller」决策：_confirm_loadout / _apply_charms /
#   _full_reset / _reset_run_state 迁入本子系统（controller 留单行转发器）；charm_* 战斗字段仍由 controller 持有，经 _ctrl 读写。
# - ctrl 标类型 DuelController（已加 class_name），成员访问获得编译期检查。

var _ctrl: DuelController          # DuelController 实例（类型标注，编译期检查）

func _init(ctrl: DuelController) -> void:
	_ctrl = ctrl


# ---------------------------------------------------------------------------
# 整备勾选
# ---------------------------------------------------------------------------

func on_card_toggled(card: Dictionary) -> void:
	var cat = card.kind
	var arr = sel_arr(cat)
	if card["selected"]:
		card["selected"] = false
		arr.erase(card["path"])
	else:
		if arr.size() >= cat_max(cat):
			_ctrl.hud._log("%s已达上限 %d" % [cat_name(cat), cat_max(cat)])
			return
		card["selected"] = true
		arr.append(card["path"])
	_ctrl.hud._update_loadout_cards_visual()
	_ctrl.hud._update_loadout_count()
	_ctrl.invalidate_state()


func sel_arr(cat: String) -> Array:
	match cat:
		"weapon":  return _ctrl.selected_loadout
		"active":  return _ctrl.selected_consumables
		"passive": return _ctrl.selected_charms
		"skill":    return _ctrl.selected_skills
	return []


# F-16（2026-11-22 修正）：本局持有判据的唯一权威——商店卡面与购买函数都调它。
# 语义：局外解锁（meta.owned_*）≠ 本局持有；只看当前装备 + 本局仓库。
#   武器：当前装备 selected_loadout ∪ 本局仓库 run_weapon_inventory
#   护符/技能：当前装备 sel_arr（无独立本局仓库）
#   消耗品：走腰带实例，可重复，不适用唯一判据（调用方单独处理）
func is_held_this_run(kind: String, path: String) -> bool:
	if path == "":
		return false
	if kind == "weapon":
		return _ctrl.selected_loadout.has(path) or _ctrl.run_weapon_inventory.has(path)
	if kind == "passive" or kind == "skill":
		return sel_arr(kind).has(path)
	return false


# 本局持有的展示文案：已装备 / 仓库已有（武器在仓库但未装备）；非唯一类返回空。
func held_status_text(kind: String, path: String) -> String:
	if kind == "weapon":
		if _ctrl.selected_loadout.has(path):
			return "已装备"
		if _ctrl.run_weapon_inventory.has(path):
			return "仓库已有"
	elif kind == "passive" or kind == "skill":
		if sel_arr(kind).has(path):
			return "已装备"
	return ""


# 该类【当前】上限（随商店「买即开槽」成长）
func cat_max(cat: String) -> int:
	match cat:
		"weapon":  return _ctrl.loadout_max
		"active":  return int(BALANCE.slot_init["active"])   # 整备勾选上限 = 1（腰带容量见 CONSUMABLE_CAP）
		"passive": return _ctrl.charm_max
		"skill":    return _ctrl.skill_max
	return 0


# 该类【天花板】（当前上限的成长终点）。返回 UNCAPPED(-1) 表示无天花板（进池类）。
func cat_cap(cat: String) -> int:
	match cat:
		"weapon":  return 2   # 2026-08-07 用户拍板：武器上限 2（主手+副手），商店不可买第 3 把
		"skill":    return 3   # 2026-08-10 用户拍板：技能槽硬上限 3（初始 1 → 商店买到 3 封顶）——防技能符号无限挤占主输出带子（武器硬限 2 的不对称稀释，见 docs/[已完成]整备结构_技能槽上限与频率规范.md）
		"active":  return int(BALANCE.slot_init["active"])   # 整备天花板 = 1（消耗品不「买即开槽」，改为腰带追加，容量见 CONSUMABLE_CAP）
		"passive": return _ctrl.CHARM_CAP
	return 0


# 该类是否还能继续「买即开槽」（无天花板恒为 true）
func can_grow_slot(cat: String) -> bool:
	var ceiling = cat_cap(cat)
	return ceiling == _ctrl.UNCAPPED or cat_max(cat) < ceiling


# I7 GAP1（2026-11-30）：技能满槽替换的真实候选——当前已装备技能的 id / 名称 / 资源路径。
# 与推演/结算同源：直接读本局 selected_skills，不做展示侧平行表。
func skill_replace_targets() -> Array:
	var out: Array = []
	for p in _ctrl.selected_skills:
		var path := String(p)
		var sd: SkillData = load(path) if path != "" else null
		var id: String = String(sd.buff_id) if sd != null and sd.buff_id != "" else path.get_file().get_basename()
		var nm: String = String(sd.buff_name) if sd != null and sd.buff_name != "" else id
		out.append({"id": id, "name": nm, "path": path})
	return out


# 天花板的显示文本（无天花板显示 ∞），供日志与 UI 复用
func cap_text(cat: String) -> String:
	var ceiling = cat_cap(cat)
	return "∞" if ceiling == _ctrl.UNCAPPED else str(ceiling)


# 「买即开槽」：把该类当前上限 +1（有天花板则不越过）
func grow_slot(cat: String) -> void:
	var ceiling = cat_cap(cat)
	match cat:
		"weapon":  _ctrl.loadout_max = (_ctrl.loadout_max + 1 if ceiling == _ctrl.UNCAPPED else min(_ctrl.loadout_max + 1, ceiling))
		"skill":   _ctrl.skill_max   = (_ctrl.skill_max + 1 if ceiling == _ctrl.UNCAPPED else min(_ctrl.skill_max + 1, ceiling))
		"passive": _ctrl.charm_max   = min(_ctrl.charm_max + 1, ceiling)
	_ctrl.invalidate_state()


func cat_name(cat: String) -> String:
	match cat:
		"weapon":  return "武器"
		"active":  return "消耗品"
		"passive": return "护符"
		"skill":    return "技能"
	return cat


func owned_arr(kind: String) -> Array:
	# 整备屏/商店读取拥有池（盘外跨局）。G7-C：技能也走 owned_skills。
	# M4-01：demo 开启时只展示白名单内内容；meta 原样保留，关闭开关后立即恢复。
	var arr: Array
	match kind:
		"weapon":  arr = _ctrl.meta["owned_weapons"]
		"passive": arr = _ctrl.meta["owned_charms"]
		"active":  arr = _ctrl.meta["owned_consumables"]
		"skill":   arr = _ctrl.meta["owned_skills"]
		_:         return []
	if _ctrl.demo_active():
		match kind:
			"weapon":  return _ctrl.demo_config.filter_weapons(arr)
			"passive": return _ctrl.demo_config.filter_items(arr)
			"active":  return _ctrl.demo_config.filter_items(arr)
			"skill":   return _ctrl.demo_config.filter_skills(arr)
	# T3 阶段 1：整备换装候选不展示归档装备（新装备选择路径）；已装备的归档装备
	# 仍留在 selected_* 里完成当前跑局，不从这里删除。
	if kind == "weapon" or kind == "skill":
		var out: Array = []
		for p in arr:
			var res: Resource = load(String(p))
			if res != null and res.get("archived") == true:
				continue
			out.append(p)
		return out
	return arr


# ---------------------------------------------------------------------------
# P2 架构还债（2026-08-24）：整备确认 / 护符被动 / 局重置（自 duel_controller 迁入）
# ---------------------------------------------------------------------------

# 整备确认：勾选清单 → 腰带实例化 → 开新局。低于最小携带数直接忽略（UI 已拦截，此处兜底）。
func confirm_loadout() -> void:
	if _ctrl.selected_loadout.size() < _ctrl.LOADOUT_MIN:
		return
	# G6-04：整备确认时把武器/护符按「带进一局」计一次图鉴使用。
	if _ctrl._codex != null:
		_ctrl._codex.note_equipped(_ctrl.selected_loadout, _ctrl.selected_charms, _ctrl.selected_skills)
	# 消耗品：整备确认时把去重勾选清单实例化为腰带格（每格独立 charges；允许后续商店重复购买同类）
	# 泛型数组属性跨对象只能 clear()/assign()，不能整体赋 []（运行时类型检查会拒绝）
	_ctrl.consumable_slots.clear()
	for path in _ctrl.selected_consumables:
		var cd: Resource = load(path)
		if cd != null:
			_ctrl._consumable_uid += 1
			_ctrl.consumable_slots.append({"path": path, "item_id": cd.item_id, "charges": cd.charges, "uid": "c%d" % _ctrl._consumable_uid})
	_ctrl.hud._hide_loadout_screen()
	full_reset()
	_ctrl.invalidate_state()   # consumable_slots 已重实例化


# 结算护符被动（整局生效）：每次开房/换装重算全部 charm_* 字段（含混合护符负面效果与乘区封顶）。
func apply_charms() -> void:
	_ctrl.charm_power_bonus = 0
	_ctrl.charm_room_shield = 0
	_ctrl.charm_interf_resist = 0
	_ctrl.charm_damage_mult = 1.0
	_ctrl.charm_shield_trickle = 0
	_ctrl.charm_heal_trickle = 0
	_ctrl.charm_pierce_chance = 0.0
	_ctrl.charm_element_boost = 0.0
	_ctrl.charm_status_boost = 1.0
	_ctrl.charm_dot_reduce = 0
	_ctrl.charm_thorns = 0.0
	_ctrl.charm_dot_amp = 0
	_ctrl.charm_free_reroll = 0
	_ctrl.charm_charge_start = 0
	_ctrl.charm_first_hit = 1.0
	_ctrl.charm_breakdown = []   # 明细只做归因，不参与结算
	# L2-E：遗物（本局收集）与护符（跨局图鉴勾选）共用同一套被动效果结算——拥有即生效。
	# 遗物不占护符槽，只是叠加进效果源数组；每局清零由 reset_run_state 负责。
	var effect_sources: Array[String] = []
	effect_sources.append_array(_ctrl.selected_charms)
	# 2026-12-13 单槽：最多只读第一件（旧档异常数组也只生效一件）。
	effect_sources.append_array((_ctrl.run_relics as Array).slice(0, 1))
	for path in effect_sources:
		var cd: Resource = load(path)
		if cd == null:
			continue
		# 表现归因：记录「这个护符提供哪种效果」，供战斗时高亮对应卡片
		_ctrl.charm_breakdown.append({
			"path": String(path),
			"effect": String(cd.effect),
			"value": int(cd.value),
			"mult": float(cd.mult_value),
			"downside_effect": String(cd.downside_effect),
		})
		match cd.effect:
			"damage_bonus":         _ctrl.charm_power_bonus += cd.value
			"room_shield":          _ctrl.charm_room_shield += cd.value
			"interference_resist":  _ctrl.charm_interf_resist += cd.value
			"shield":               _ctrl.charm_shield_trickle += cd.value   # 守备护符：每回合护盾涓流
			"heal":                _ctrl.charm_heal_trickle += cd.value    # 回春护符：每回合回复
			"damage_mult":
				_ctrl.charm_damage_mult *= cd.mult_value   # 护符乘数增值（封顶在循环后）
			"armor_pierce":          _ctrl.charm_pierce_chance = max(_ctrl.charm_pierce_chance, cd.mult_value)   # 破甲护符（T2）：取最高穿透概率
			"element_boost":         _ctrl.charm_element_boost += cd.mult_value                            # 元素优势护符（T2）：克制倍率加法叠加
			"status_boost":          _ctrl.charm_status_boost *= cd.mult_value                             # 状态护符（T2）：DoT 乘数
			"dot_reduce":           _ctrl.charm_dot_reduce += cd.value                                    # 蚀毒壁垒护符（2026-08-09）：玩家侧挂毒量 -N/回合
			"thorns":               _ctrl.charm_thorns = max(_ctrl.charm_thorns, cd.mult_value)                 # 石屑之心（信物）：反弹比例取最高
			"dot_amp":              _ctrl.charm_dot_amp += cd.value                                       # 毒腺囊（信物）：挂 DoT 层数 +N
			"free_reroll":          _ctrl.charm_free_reroll += cd.value                                   # 迷宫回声（信物）：免费货架刷新次数
			"charge_start":         _ctrl.charm_charge_start += cd.value                                  # 深渊凝视（信物）：每回合开始充能 +N
			"first_hit":            _ctrl.charm_first_hit = max(_ctrl.charm_first_hit, cd.mult_value)           # 碎片王冠（信物）：首击倍率取最高
		# 混合护符的负面效果（未来卡用）：与正面同枚举、加成型数值取反、乘区型乘 downside_mult
		if cd.downside_effect != "":
			match cd.downside_effect:
				"damage_bonus":         _ctrl.charm_power_bonus -= cd.downside_value
				"room_shield":          _ctrl.charm_room_shield -= cd.downside_value
				"interference_resist":  _ctrl.charm_interf_resist -= cd.downside_value
				"shield":               _ctrl.charm_shield_trickle -= cd.downside_value
				"heal":                _ctrl.charm_heal_trickle -= cd.downside_value
				"damage_mult":          _ctrl.charm_damage_mult *= cd.downside_mult
				"armor_pierce":         _ctrl.charm_pierce_chance = max(0.0, _ctrl.charm_pierce_chance - cd.downside_value / 100.0)
				"element_boost":        _ctrl.charm_element_boost = max(0.0, _ctrl.charm_element_boost - cd.downside_mult)
				"status_boost":         _ctrl.charm_status_boost = max(1.0, _ctrl.charm_status_boost - (1.0 - cd.downside_mult))
				"dot_reduce":           _ctrl.charm_dot_reduce = max(0, _ctrl.charm_dot_reduce - cd.downside_value)
				"thorns":               _ctrl.charm_thorns = max(0.0, _ctrl.charm_thorns - cd.downside_mult)
				"dot_amp":              _ctrl.charm_dot_amp = max(0, _ctrl.charm_dot_amp - cd.downside_value)
				"free_reroll":          _ctrl.charm_free_reroll = max(0, _ctrl.charm_free_reroll - cd.downside_value)
				"charge_start":         _ctrl.charm_charge_start = max(0, _ctrl.charm_charge_start - cd.downside_value)
				"first_hit":            _ctrl.charm_first_hit = max(1.0, _ctrl.charm_first_hit - (1.0 - cd.downside_mult))
	# 总护符乘区硬上限（防失控膨胀）
	_ctrl.charm_damage_mult = min(_ctrl.charm_damage_mult, BALANCE.charm_mult_cap)
	var charm_log = "护符已装配：伤害+%d / 开局护盾+%d / 每回合护盾+%d / 每回合回血+%d / 抗扰+%d" % [_ctrl.charm_power_bonus, _ctrl.charm_room_shield, _ctrl.charm_shield_trickle, _ctrl.charm_heal_trickle, _ctrl.charm_interf_resist]
	if _ctrl.charm_damage_mult != 1.0:
		charm_log += " / 伤害×%s" % ElementCounter.fmt_mult(_ctrl.charm_damage_mult)
	if _ctrl.charm_pierce_chance > 0.0:
		charm_log += " / 破甲穿透 %d%%" % int(_ctrl.charm_pierce_chance * 100)
	if _ctrl.charm_element_boost > 0.0:
		charm_log += " / 元素优势+%s" % ElementCounter.fmt_mult(_ctrl.charm_element_boost)
	if _ctrl.charm_status_boost != 1.0:
		charm_log += " / 状态×%s" % ElementCounter.fmt_mult(_ctrl.charm_status_boost)
	if _ctrl.charm_dot_reduce > 0:
		charm_log += " / 蚀毒壁垒（挂毒量-%d/回合）" % _ctrl.charm_dot_reduce
	if _ctrl.charm_thorns > 0.0:
		charm_log += " / 荆棘反弹 %d%%" % int(_ctrl.charm_thorns * 100)
	if _ctrl.charm_dot_amp > 0:
		charm_log += " / 挂毒层+%d" % _ctrl.charm_dot_amp
	if _ctrl.charm_free_reroll > 0:
		charm_log += " / 免费刷新×%d" % _ctrl.charm_free_reroll
	if _ctrl.charm_charge_start > 0:
		charm_log += " / 充能+%d/回合" % _ctrl.charm_charge_start
	if _ctrl.charm_first_hit != 1.0:
		charm_log += " / 首击×%s" % ElementCounter.fmt_mult(_ctrl.charm_first_hit)
	_ctrl.hud._log(charm_log)
	_ctrl.invalidate_state()


# 整局重置：新局状态清零 + 抽房 + 建池 + 开首房（_confirm_loadout 入口）。
# M-04：线性 RoomData 流程是唯一正式入口，按 3 幕 × 8 房建立本局房间序列。
func full_reset() -> void:
	_ctrl._reset_run_state()   # 包含遥测/P1 统计清零；避免只重置局内状态而漏掉每局计数器
	# I7 GAP2：回路仓库/装备跨局持久化——reset_run 清运行态后，从大厅存档恢复已拥有/已装备。
	if _ctrl.circuit_system != null:
		_ctrl.circuit_system.restore_for_run()
	# G2-1：开局携带武器自动加入本局仓库（三态：当前已装备 ⊆ 本局已拥有）。
	# 必须在 _reset_run_state（清空仓库）之后填充，否则会被清掉。
	for wpath in _ctrl.selected_loadout:
		if not _ctrl.run_weapon_inventory.has(wpath):
			_ctrl.run_weapon_inventory.append(wpath)
	_ctrl.ROOMS = _ctrl._build_run()
	# 体验单（2026-12-10）B 组：节点状态机开关。默认关闭；打开后随新局建立第一幕节点。
	# 体验单（2026-12-11 B 组）：打开后由节点状态机接管 ROOMS——不再开局铺满，
	# 每结算一个节点才追加一间房；流程从章节头 + 第一个岔路候选开始。
	if _ctrl.node_mode_enabled():
		_ctrl.ROOMS.clear()
		_ctrl.run_nodes = _ctrl.RUN_NODES.new(_ctrl)
		_ctrl.run_nodes.begin_act(1)
	_ctrl._build_pool(_ctrl.selected_loadout)
	if _ctrl._journal != null:
		_ctrl._journal.start_run()   # G5 工具：本局自动记录开始（线性模式）
	if _ctrl.run_nodes != null:
		_ctrl._node_start_run()
	else:
		_ctrl._start_room(0)
		_ctrl.show_chapter_intro_at_run_start()   # M-02b：ACT1 开幕公开（不阻塞）
	_ctrl.invalidate_state()


# S4-2：回整备时清理「整备页会读到」的本局残留，字段级最小范围。
# 不调用 reset_run_state()：其 _run_summary.snapshot() 非幂等，回整备快照→铁砧花点→再配装
# 二次快照会漏算本局新收藏；也不触发 journal.start_run / note_act_boon。
# 整备页读取证据：cat_max()(loadout_scene.gd:245,295)、
# _refresh_preview()(loadout_scene.gd:665)、strip_diff()(forge_style_system.gd:227-230)。
func reset_loadout_visible_state() -> void:
	# 商店扩槽：整备页槽位条/计数直接显示，必须回基线
	_ctrl.loadout_max = int(_ctrl.SLOT_INIT["weapon"])
	_ctrl.skill_max = int(_ctrl.SLOT_INIT["skill"])
	_ctrl.charm_max = int(_ctrl.SLOT_INIT["passive"])
	# 预览/铸式按需读取的本局层
	_ctrl._reward_system.run_symbol_bonus = {}
	_ctrl.mastery.reset_run()
	_ctrl.deprived_level = 0
	_ctrl.room_element_mult = {}
	_ctrl.pending_chaos = false
	_ctrl.pending_steal_reel = -1
	_ctrl.pending_auto_stop = false
	_ctrl.pending_attune = false
	_ctrl.pending_confuse_reel = -1
	_ctrl.confused_cols.clear()
	_ctrl.lock_cols.clear()
	_ctrl.pending_interf_types.clear()
	_ctrl.steal_all_columns = false
	_ctrl.boss_trash = 0


# 新一局公共状态重置（不含开战）：由 full_reset 调用（战败回整备只做上面的字段级最小清理，
# 不调用本方法，避免 _run_summary.snapshot() 二次快照漏算本局新收藏）。
# 槽位成长/金币/商店/奖励等全部回到初始。
func reset_run_state() -> void:
	_ctrl.train_points = 0            # ⚠ 已废弃字段清零（训练点系统 2026-08-14 移除，保留字段兼容旧存档）
	# 2026-08-14 fix：新一局生命上限回基础值——体魄/局内奖励（maxhp/maxhp_heal）不跨局，
	# 否则战败回整备再出发时 player_hp_max 沿用上局膨胀值（曾出现 280+/100 的"HP 未重置"）。
	_ctrl.player_hp_max = int(BALANCE.player_hp_base)
	_ctrl.player_hp = _ctrl.player_hp_max
	_ctrl.in_interroom = false                     # opt-in 商店：新一局不可能处于房间歇态
	_ctrl.gold = int(BALANCE.starting_gold)        # 新一局金币重置为起始值（单一真源 balance_config.tres）
	# 新一局四类槽位回到初始配额（商店「买即开槽」可再逐步扩至各自天花板）
	_ctrl.loadout_max = int(_ctrl.SLOT_INIT["weapon"])
	_ctrl.skill_max = int(_ctrl.SLOT_INIT["skill"])
	_ctrl.charm_max = int(_ctrl.SLOT_INIT["passive"])
	_ctrl._shop_system.reset_run()   # 商店状态清零（购入价记录 + 金币升级等级）
	_ctrl._reward_system.reset_run()   # 本局加成层清零（符号灌注 / 伤害加成 / 下一房护盾）
	_ctrl.run_relics.clear()            # L2-E：本局遗物栏清零（跨局图鉴 owned_charms 不动）
	_ctrl.pending_boss_relic = ""        # 2026-12-13 单槽：新局无待决遗物
	_ctrl.growth.reset_run()           # M2-01：历练经验 / 等级 / 技艺清零
	_ctrl.mastery.reset_run()          # M2-02：武器熟练 / 铭印 / 欠选清零
	if _ctrl._trim != null:
		_ctrl._trim.reset_run()        # G7-B B1：本局精简状态与每幕次数清零
	_ctrl._post_battle.reset_run()     # M1：战后成长队列清零
	# G2-1：本局武器仓库清零（不落盘；开局携带武器由 confirm_loadout 重新写入）。
	# 与 meta["owned_weapons"]（局外永久收藏）严格分离。
	_ctrl.run_weapon_inventory.clear()
	# 当前线性房间入口状态清零；ROOMS 由 full_reset 重建。
	_ctrl.current_room = null
	_ctrl.current_act = 1
	_ctrl.current_room_ria = -1
	_ctrl.invalidate_state()
