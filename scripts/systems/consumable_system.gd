class_name ConsumableSystem
extends RefCounted

# consumable_system — 消耗品使用系统（2026-08-09 从 duel_controller 拆分）
#
# 职责：腰带槽位守卫/定位/扣次、按 effect 分发效果（purify/heal/assault/reroll/element）、
# 空槽移除与面板刷新。
# 新增消耗品效果 = 在此文件加一个 use_xxx() 函数 + match 一行，controller 零改动。
#
# 状态共享：consumable_slots / enemy_intent / player_frost / player_hp / assault_next_spin /
# room_element_mult 等仍由 DuelController 持有，本系统经 _ctrl 读写（与 shop/reward 同模式）；
# 跨系统调用（重转 _free_spin、精华注入 _build_pool/reel_system）走 _ctrl。

var _ctrl  # DuelController


func _init(ctrl) -> void:
	_ctrl = ctrl


# 战斗中使用消耗品（HUD 腰带格点击入口：hud.consumable_used -> controller -> 本方法）
func use(uid: String) -> void:
	if _ctrl.in_loadout or _ctrl.in_interroom or _ctrl.game_state != DuelController.FlowState.PLAYING or _ctrl._busy:
		return
	var target = -1
	for i in range(_ctrl.consumable_slots.size()):
		if _ctrl.consumable_slots[i]["uid"] == uid:
			target = i
			break
	if target < 0:
		return
	var slot = _ctrl.consumable_slots[target]
	if slot["charges"] <= 0:
		_ctrl.hud._log("「%s」已用尽" % slot["item_id"])
		return
	var data: Resource = load(slot["path"])
	if data == null:
		return
	# T3-J4：治疗消耗品每房一次；第二次直接拒绝，不扣次数、不改库存。
	if str(data.effect) == "heal" and bool(_ctrl.heal_consumable_used_this_room):
		_ctrl.hud._log("「%s」本房间已使用过治疗消耗品（每房限一次）" % String(data.item_name))
		_ctrl.hud._show_action_feedback("治疗：本房已用")
		return
	# T3-J3：本局免费重转预算为 0 时拒绝，不扣道具次数、不进入空转。
	if str(data.effect) == "reroll" and int(_ctrl.free_spin_budget) <= 0:
		_ctrl.hud._log("「%s」本局免费重转预算已用尽（共享 2 次）" % String(data.item_name))
		_ctrl.hud._show_action_feedback("重转：预算已尽")
		return
	slot["charges"] -= 1
	if str(data.effect) == "heal":
		_ctrl.heal_consumable_used_this_room = true
	if _ctrl._codex != null:
		_ctrl._codex.note_used(String(slot["path"]))   # G6-04：图鉴使用次数
	if _ctrl._journal != null:
		_ctrl._journal.note_consumable(String(data.item_name))   # G5 工具：自动记录消耗品使用
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_consumable(str(data.effect))   # G7-D：记录真实对策使用
	match data.effect:
		"purify":  use_purify(data)
		"cleanse": use_cleanse(data)
		"heal":    use_heal(data)
		"assault": use_assault(data)
		"reroll":  await use_reroll(data)
		"element": use_element(data)
		"attack":  use_attack(data)
		"armor_shred": use_armor_shred(data)
		"trim_belt": use_trim_belt(data)
	# 勇者的阴影 P3 和解检测（heal/purify/cleanse 消耗品使用通知；显式判空）
	if _ctrl.current_gimmick != null:
		_ctrl.current_gimmick.on_consumable_used(_ctrl, str(data.effect))
	refresh_panel()
	if slot["charges"] <= 0:
		_ctrl.consumable_slots.remove_at(target)
		refresh_panel()   # 4 cell 永远在位，只刷状态；charges=0 槽位自动变空
		_ctrl.hud._log("「%s」已用尽，移出腰带（可于商店补给）" % slot["item_id"])
	_ctrl.hud._refresh_meta()
	_ctrl.invalidate_state()   # 玩家状态/意图/腰带（gimmick on_consumable_used 写入一并覆盖）


# 净化药剂（2026-08-09 职责收敛）：只抵消敌人干扰意图（T20：IntentData.purifiable）。
# 玩家侧状态（frost 冻结 / DoT 毒层）改由清净药剂（cleanse）解——净化不再跨「BOSS 侧 / 玩家侧」双职责。
# 精简剪：授予 1 次精简（符号 -1 格 / 卸除技能）。
# 具体减哪一格在线性营地「整理」入口选择；次数记在本局账上，取消对话框不损失次数。
func use_trim_belt(data: Resource) -> void:
	if _ctrl._trim == null:
		return
	var n: int = maxi(1, int(data.value))
	_ctrl._trim.grant(n)
	_ctrl.hud._log("✂ 精简剪：获得 %d 次精简（在营地「整理」使用）" % n)


func use_purify(data: Resource) -> void:
	var it_data: IntentData = _ctrl.enemy_intent.get("data")
	var purifiable: bool = it_data.purifiable if it_data != null else _ctrl.enemy_intent.get("type") in ["jam", "lock", "chaos", "auto_stop"]
	var negated := ""
	if purifiable:
		var t = _ctrl.enemy_intent.get("type")
		_ctrl.enemy_intent = {"data": null, "type": "none", "value": 0}
		negated = _ctrl._intent_name(t)
		_ctrl.hud._log("%s：抵消了敌人的%s" % [data.item_name, negated])
	# 2026-11-12 Step 1：净化同时解除「转轮干扰类」减益（目盲/缠绕）——
	# 与清净药剂（毒/灼烧/冻结/虚弱…状态类）职责分离，互不越界。
	var cleared: Array[String] = []
	if _ctrl.debuffs != null:
		cleared = _ctrl.debuffs.clear_interference(_ctrl)
		if not cleared.is_empty():
			_ctrl.hud._log("%s：解除 %s" % [data.item_name, "、".join(cleared)])
	if negated == "" and cleared.is_empty():
		_ctrl.hud._log("%s：当前无干扰意图/转轮减益可清除" % data.item_name)
		_ctrl.hud._show_action_feedback("净化：无目标")
		return
	if negated != "":
		var fb := "净化：抵消" + negated
		if not cleared.is_empty():
			fb += "·" + "、".join(cleared)
		_ctrl.hud._show_action_feedback(fb)
	else:
		_ctrl.hud._show_action_feedback("净化：" + "、".join(cleared))


# 清净药剂（2026-08-09 新增）：解除玩家自身负面状态——frost 冻结解冻 + DoT 毒层清零。
# 职责单一：只作用于玩家侧，与净化药剂（敌人意图）分工。
func use_cleanse(data: Resource) -> void:
	var cleaned_any := false
	var tags: Array[String] = []
	if _ctrl.player_frost > 0:
		_ctrl.player_frost = 0
		_ctrl.frozen_cols.clear()   # 动态 _ctrl 访问下不能直接赋 []（untyped 数组赋 typed Array[int] 字段会运行时类型错误）
		# 解冻立即刷新转轮格子（撤掉冻结蓝框），本回合即可正常转动（2026-08-13 落地：冻结不衰减后解冻须即时生效）
		for r in _ctrl.REELS:
			_ctrl.hud._refresh_cell(r, 0)
		_ctrl.hud._log("清净药剂：驱散寒霜，冻结转轮恢复！")
		tags.append("寒霜")
		cleaned_any = true
	if int(_ctrl.player_status.get("poison", 0)) > 0:
		_ctrl.player_status["poison"] = 0
		_ctrl.hud._log("清净药剂：驱散酸蚀，毒层清零！")
		tags.append("酸蚀")
		cleaned_any = true
	# 2026-11-12 Step 3：灼烧同属玩家侧 DoT，由清净一并解除
	if int(_ctrl.player_status.get("burn", 0)) > 0:
		_ctrl.player_status["burn"] = 0
		_ctrl.hud._log("清净药剂：扑灭灼烧，火层清零！")
		tags.append("灼烧")
		cleaned_any = true
	# 2026-11-12 Step 1：状态类减益（虚弱/易伤/腐蚀/禁疗/反噬）统一由清净解除。
	if _ctrl.debuffs != null:
		var cleared: Array[String] = _ctrl.debuffs.clear_status(_ctrl)
		if not cleared.is_empty():
			_ctrl.hud._log("清净药剂：解除 %s" % "、".join(cleared))
			for nm in cleared:
				tags.append(nm)
			cleaned_any = true
	if not cleaned_any:
		_ctrl.hud._log("清净药剂：当前无寒霜/酸蚀/负面状态可清除")
		_ctrl.hud._show_action_feedback("清净：无状态")
	else:
		_ctrl.hud._show_action_feedback("清净：" + "、".join(tags))


func use_heal(data: Resource) -> void:
	# 2026-11-12 Step 1：禁疗让治疗收益 -50%（不完全禁止），消耗品治疗同样折算。
	var heal_mult: float = _ctrl.debuffs.heal_mult() if _ctrl.debuffs != null else 1.0
	var amount: int = int(round(float(data.value) * heal_mult))
	if heal_mult != 1.0:
		_ctrl.hud._log("🚫 禁疗：治疗收益 ×%s" % ElementCounter.fmt_mult(heal_mult))
	var before := int(_ctrl.player_hp)
	_ctrl.player_hp = mini(_ctrl.player_hp_max, _ctrl.player_hp + amount)
	var gain := int(_ctrl.player_hp) - before
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_heal(gain, 0, "consumable")   # T1.8 分来源观测
	_ctrl.hud._log("%s：回复 %d HP（现 %d）" % [data.item_name, amount, _ctrl.player_hp])
	_ctrl.hud._show_action_feedback(("恢复+%d" % gain) if gain > 0 else "恢复：已满")


func use_assault(data: Resource) -> void:
	_ctrl.assault_next_spin = data.value
	_ctrl.hud._log("%s：下一次转轮伤害 ×%d" % [data.item_name, data.value])
	_ctrl.hud._show_action_feedback("强化×%d" % int(data.value))


func use_reroll(data: Resource) -> void:
	# value = 道具上限次数（重转卷轴 1；赦免令 2；重铸风暴 3）。
	# T3-J3：三件道具共享本局 free_spin_budget=2；实际执行 = min(value, 剩余预算)。
	var want: int = maxi(1, int(data.value))
	var times: int = mini(want, maxi(0, int(_ctrl.free_spin_budget)))
	if times <= 0:
		_ctrl.hud._log("%s：本局免费重转预算已用尽（共享 2 次）" % data.item_name)
		_ctrl.hud._show_action_feedback("重转：预算已尽")
		return
	_ctrl.hud._log("%s：免费重转 %d 次（本道具最多再重转 %d 次）" % [data.item_name, times, times])
	_ctrl.hud._show_action_feedback("重转×%d" % times)
	for i in times:
		_ctrl.free_spin_budget = maxi(0, int(_ctrl.free_spin_budget) - 1)
		await _ctrl._free_spin()


# 元素精华：本房间内向转轮池注入对应元素攻击符号（多一种攻击方式），新房间失效
func use_element(data: Resource) -> void:
	if DuelController.ESSENCE_SYMBOLS.has(data.element):
		_ctrl.room_element_mult[data.element] = true
		_ctrl.hud._log("元素精华（%s）：转轮注入%s系攻击符号「%s」！" % [data.item_name, ElementCounter.label(data.element), DuelController.ESSENCE_SYMBOLS[data.element].name])
		_ctrl.hud._popup("✨%s符号入池" % ElementCounter.label(data.element), ElementCounter.color(data.element), _ctrl.hud._player_sprite_anchor())
		_ctrl.hud._show_action_feedback("元素注入：%s" % ElementCounter.label(data.element))
		_ctrl._build_pool(_ctrl.selected_loadout)
		_ctrl.reel_system.build_strips()
		_ctrl.reel_system.reset_grid()
		_ctrl.hud._refresh_meta()


# 攻击型消耗品（2026-08-14，docs/BOSS信物_设计方案.md 讨论落地）：立即元素伤害 + 可选对敌挂状态。
# 规则：带元素参与克制（×1.5/×0.85）+ 克制命中充能 +1；不吃 assault（assault 是「下次转轮」专属）；
# 伤害先破甲后掉血（apply_enemy_damage）；挂层走 enemy_status（tick_status 每回合结算，DoT 无视护甲）。
func use_attack(data: Resource) -> void:
	var elem: String = data.element
	var em: float = ElementCounter.multiplier(elem, _ctrl.enemy_element) if elem != "none" else 1.0
	var dmg: int = int(round(float(data.value) * em))
	if dmg > 0:
		_ctrl.combat.apply_enemy_damage(float(dmg), false)
		if em > 1.0:
			_ctrl.charge_points += 1   # 克制命中充能（与转轮符号一致）
	var st: String = data.status_type
	var stacks: int = data.status_value
	if st != "" and stacks > 0:
		_ctrl.add_enemy_status(st, stacks)
	_ctrl.hud._log("%s：%d 伤害%s%s" % [data.item_name, dmg, " [克制]" if em > 1.0 else "", ("，敌人获得状态: " + _ctrl.status_system.status_summary({st: stacks})) if stacks > 0 else ""])
	_ctrl.hud._show_action_feedback(("伤害-%d" % dmg) if dmg > 0 else "伤害：0")
	if dmg > 0:
		_ctrl.hud._popup("-%d%s" % [dmg, " [克制]" if em > 1.0 else ""], Palette.POP_DAMAGE, _ctrl.hud._enemy_sprite_anchor())
	if stacks > 0:
		_ctrl.hud._popup(_ctrl.status_system.status_summary({st: stacks}), Palette.POP_STATUS, _ctrl.hud._enemy_sprite_anchor())


# 破甲酸液（2026-08-14）：立即清除敌人 N 点护甲（破甲节奏的消耗品版——茧居闭合期/铁瓮叠甲窗口即时解）。
func use_armor_shred(data: Resource) -> void:
	var shred: int = mini(int(data.value), _ctrl.enemy_armor)
	_ctrl.enemy_armor -= shred
	_ctrl.hud._log("%s：清除护甲 %d（剩 %d）" % [data.item_name, shred, _ctrl.enemy_armor])
	_ctrl.hud._show_action_feedback(("破甲-%d" % shred) if shred > 0 else "破甲：无护甲")
	if shred > 0:
		_ctrl.hud._popup("💥破甲-%d" % shred, Palette.POP_DAMAGE, _ctrl.hud._enemy_sprite_anchor())


func refresh_panel() -> void:
	_ctrl.hud._refresh_consumable_panel()
