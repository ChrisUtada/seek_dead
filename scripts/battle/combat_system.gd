class_name CombatSystem
extends RefCounted

# combat_system — 战斗结算系统（2026-08-09 从 duel_controller 拆分）
#
# 职责：单回合结算（evaluate 编排四阶段：_phase_symbols / _phase_defense / _phase_counter / _phase_attack）、
# 符号贡献（_contribute：伤害/护盾/治疗/状态/特殊）、伤害分解行、敌人攻防、
# 三连破甲/核爆、增益/状态 tick、属性聚合层（_agg_*）。
#
# 状态共享：全部战斗状态（grid / enemy_* / player_* / player_buffs / 护符）
# 仍由 DuelController 持有，本系统经 _ctrl 读写（与 shop_system 同一模式）；
# BOSS 机制钩子（current_gimmick.on_special_triple / on_damaged）回调传 _ctrl。
#
# 唯一 async 入口：evaluate()（内部 await 间隔，供飘字/动画演出）。

const PATTERN_MATCHER = preload("res://scripts/battle/pattern_matcher.gd")
const PATTERN_EFFECTS = preload("res://scripts/battle/pattern_effects.gd")
# W4（2026-12-06）：三连判定单一真源（无 class_name，按 preload 常量取用）。
const TripleRule = preload("res://scripts/battle/triple_rule.gd")
# W4 混乱反噬（W0 §5 冻结值）：自伤 = 该格面板基础攻击 × 50%，单次上限 maxHP × 8%（至少 1）。
const CONFUSE_SELF_RATIO := 0.5
const CONFUSE_CAP_PCT := 0.08

# 飘字节奏（2026-11-16）：同一回合内金币/护盾/治疗/状态会在不同阶段各自弹字，
# 原先它们在同一帧出生，即使有堆叠偏移也像一次性刷屏。这里在「连续第二条及以后」的
# 弹字前插入短间隔，让玩家能逐个读到。单条飘字不加延迟，空转回合不受影响。
const POPUP_BEAT := 0.36
# 护符图标闪起后、对应数值弹出前的停顿（实现「闪一下 → 数值出现」的顺序）
const CHARM_FLASH_HOLD := 0.30
# 三格扫描结束到开始出数值之间的停顿
const SWEEP_TO_NUMBERS_HOLD := 0.25

var _ctrl  # DuelController

# L3 §6.1 意图系统：敌人蓄力重击(heavy)时，本回合防御/治疗符号收益倍率。
# 在 evaluate 开头按 enemy_intent 计算一次，contribute 的 shield/heal 分支读取；只作用于符号，
# 不动护符/铁壁/回春等聚合来源——聚焦"看意图改按停目标"的决策。
const HEAVY_INTENT_DEFENSE_MULT := 1.5
var _intent_defense_mult: float = 1.0

# 本回合是否已经弹过「收益类」飘字（金币/护盾/治疗/状态）。
# 用于给第二条及以后的飘字插入 POPUP_BEAT 间隔；伤害飘字不参与（它在攻击阶段、
# 且必须紧跟扣血，延迟反而会加剧「血条先变、数字后到」）。
var _popup_fired_this_turn: bool = false
# 护符本回合是否已经脉冲过（一回合最多闪一次，避免刷屏）
var _charm_pulsed_this_turn: bool = false
# 本回合待播报的护符（结算阶段只记账，播报阶段才闪）
var _pending_defense_charms: Array = []
var _pending_damage_charms: Array = []
# 播报节奏
# T4（2026-12-05）：读格 0.42→0.32、治疗 1.55→1.45、收尾 0.85→0.60。
# 只改表现等待，结算顺序/数值/RNG 不变；planned_* 仍按新值累计。
const CELL_PRESENT_STEP := 0.32      # 逐格播报：每格亮起 + 出数后的停留（所有回合统一）
const HEAL_SFX_HOLD := 1.45           # 治愈音 sym_heal.wav 实测 1.50s，可听内容约至 1.45s；停留 1.45s 保证两段治疗音不重叠，余 0.05s 衰减尾允许与下一格轻微相接
const ATTACK_FLASH_HOLD := 0.36     # 攻击格齐亮后、总伤害数字出现前的停顿
const TURN_TAIL_HOLD := 0.60        # 播报结束到敌方回合之间的留白
# T3-M1（2026-11-28）：≥2 个护盾格合并为「齐亮 + 单次汇总飘字 + 单次等待」。
# 合并等待跟随即逐格间隔 CELL_PRESENT_STEP；T4 起 0.42→0.32：
# 2 格时护盾段 0.64→0.32（恰降 50.0%，达标边界），3 格时 0.96→0.32（降 66.7%）；
# 单盾格回合沿用原逐格路径，时长随 CELL_PRESENT_STEP 同步。
const SHIELD_MERGE_HOLD := 0.32
# N-04（2026-11-21）：牌谱提示时序——只在牌谱实际触发时增加短停顿，普通 SPIN 零额外等待。
const PATTERN_BANNER_HOLD := 0.34   # 牌谱名称短提示：先看清牌型，再看到伤害数字
const PATTERN_CONTRIB_HOLD := 0.30  # 符号/牌谱追加贡献 → 总伤害之间的短停顿

# ============================================================================
# T3-M0（2026-11-28）：表现等待时长只读累计器。
# 只记账，不改任何 await 时长/顺序/返回，不消耗 RNG，不新增玩家侧 UI。
# planned 在 presentation_skip 判断**之前**累计，因此 skip 开/关不改变 planned；
# actual 是真正走 create_timer 的计划秒数，skipped 是被跳过标志压掉的计划秒数，
# 恒有 actual + skipped == planned（仅统计 _present_wait 这一个统一入口）。
# 结算耗时单独累计，用于把「结算 / 表现 / 加载与输入」拆开统计（D4）。
# ============================================================================
var presentation_timing_enabled := true   # 测试用开关；关闭时只停止记账，行为不变
var presentation_planned_turn := 0.0
var presentation_planned_room := 0.0
var presentation_planned_run := 0.0
var presentation_actual_waited := 0.0
var presentation_skipped_seconds := 0.0
# 护盾格（kind="shield"）的等待秒数单独计入，供「护盾格数 vs 护盾段 planned」对照。
var presentation_shield_turn := 0.0
var presentation_shield_room := 0.0
var presentation_shield_run := 0.0
# 结算耗时（微秒）与表现分开：evaluate 的纯结算阶段，不含 _present_turn。
var presentation_settlement_usec_turn := 0
var presentation_settlement_usec_room := 0
var presentation_settlement_usec_run := 0

# ============================================================================
# T3-M1（2026-11-28）：护盾合并表现的只读观测字段（契约测试用，不参与结算）。
# 合并只作用于 kind=="shield" 的格子；治疗/伤害/状态/金币播报保持原样。
# ============================================================================
var shield_merge_enabled := true          # 测试用开关：关闭即回到逐格护盾表现（仅表现层）
var shield_present_groups_turn := 0       # 本回合合并组数（≥2 盾格时为 1）
var shield_present_cells_turn := 0        # 本回合纳入合并组的盾格数
var shield_present_last_text := ""        # 本回合汇总飘字文本，如「护盾 +N」


# 回合边界：只重置回合级读数，不碰 room/run 累计。
func presentation_begin_turn() -> void:
	presentation_planned_turn = 0.0
	presentation_shield_turn = 0.0
	shield_present_groups_turn = 0
	shield_present_cells_turn = 0
	shield_present_last_text = ""


# 房间边界：只重置房间级读数，不碰 run 累计。
func presentation_begin_room() -> void:
	presentation_planned_room = 0.0
	presentation_shield_room = 0.0
	presentation_settlement_usec_room = 0


# 新局边界：全部清零（含 actual/skipped 对账项）。
func presentation_begin_run() -> void:
	presentation_begin_room()
	presentation_begin_turn()
	presentation_planned_run = 0.0
	presentation_shield_run = 0.0
	presentation_actual_waited = 0.0
	presentation_skipped_seconds = 0.0
	presentation_settlement_usec_run = 0


# 测试读取接口（不暴露给玩家）：清空或快照全部只读计数。
func presentation_reset() -> void:
	presentation_timing_enabled = true
	presentation_begin_run()


func presentation_snapshot() -> Dictionary:
	return {
		"enabled": presentation_timing_enabled,
		"planned_turn": presentation_planned_turn,
		"planned_room": presentation_planned_room,
		"planned_run": presentation_planned_run,
		"actual_waited": presentation_actual_waited,
		"skipped_seconds": presentation_skipped_seconds,
		"shield_turn": presentation_shield_turn,
		"shield_room": presentation_shield_room,
		"shield_run": presentation_shield_run,
		"settlement_ms_turn": float(presentation_settlement_usec_turn) / 1000.0,
		"settlement_ms_room": float(presentation_settlement_usec_room) / 1000.0,
		"settlement_ms_run": float(presentation_settlement_usec_run) / 1000.0,
	}


# 收益类飘字：本回合第一条立刻弹，之后每条前插一个短间隔。
func _popup_gain(text: String, color: Color, anchor: Control) -> void:
	if _popup_fired_this_turn:
		await _ctrl.get_tree().create_timer(POPUP_BEAT, false).timeout
	if _ctrl.in_loadout:
		return
	_popup_fired_this_turn = true
	_ctrl.hud._popup(text, color, anchor)

# Step 4（2026-11-11）：本回合结果反馈的分类累计。只供 HUD 文案，不参与结算。
# 破甲量 = 特殊三连真正清掉的护甲；核爆 = 对应的穿透伤害。
var _turn_armor_cleared := 0
var _turn_counter_burst := 0

# N-03（2026-11-21）：敌人侧伤害分解账本（本回合累计，结算时顺带记，UI 只读不重算）。
# apply_enemy_damage 是敌人 HP/护甲的唯一变更点，分解值在这里记，保证「预览 = 结算」。
# 整段清甲（on_counter 的 enemy_armor=0）已由 _turn_armor_cleared 记，
# 这里的 _turn_enemy_armor_consumed 只记非穿透伤害真正吃掉的护甲，两者相加 = 敌人护甲总损失。
var _turn_enemy_armor_consumed := 0
var _turn_enemy_pierce_damage := 0
var _turn_enemy_hp_direct := 0

# T3-1（对应基线 §5 T3-1，2026-11-26）：已迁移武器的状态触发去重集合——每把武器每次 SPIN 至多判定一次。
# 键 = 武器 id（acc["source_dmg"] 的键）。未迁移武器不会写入这里，故空集是常态。
var _migrated_status_done := {}
# T3-H H-Step 3（2026-11-28）：技能命中赋状态去重——每技能每次 SPIN 至多一次。
# 键 = 技能 id（source_id 去掉 "skill:" 前缀）；未配置 on_hit_status 的技能不会写入。
var _skill_status_done := {}


func _init(ctrl) -> void:
	_ctrl = ctrl


# 单符号贡献：按 kind 路由到伤害/护盾/治疗/状态/特殊。acc 为回合累计字典（见 evaluate）。
func contribute(sym: SymbolData, raw: int, acc: Dictionary, elem: String, source_id: String = "", family_raw: int = -1, family_lead: bool = true) -> void:
	# raw = 当前来源的格数；family_raw = 同符号族总格数。混合来源各自结算，三连倍率只按符号族触发一次。
	var mult = raw
	var combo_raw: int = raw if family_raw < 0 else family_raw
	var sk: String = ReelSystem.source_key(sym.resource_path, source_id)
	var item_power: float = _ctrl._weapon_power_map.get(sk, _ctrl._weapon_power_map.get(sym.resource_path, 0.0))
	var flat: float = item_power + agg_power_flat() if item_power > 0.0 else sym.base + agg_power_flat()
	# bonus = 非 sym.base 部分（攻击力差值 + 元进度聚合），供 push_dmg_line 分解展示（恒等式 flat = sym.base + bonus）
	var bonus: float = flat - sym.base
	# 逐符号元素克制倍率（Phase G v2.0：通用元素乘区，奖罚并存·温和；共鸣可对该元素加成）
	# T2 元素优势护符：克制时额外加法加成（×1.5 → ×1.5+boost），抵抗/中性不生效（鼓励带对元素）
	# 2026-08-09：治疗/护盾/状态符号豁免元素乘区——不造成伤害，克制/抗性/核爆一律不参与
	var em: float = 1.0
	if sym.kind == "damage" or sym.kind == "special":
		em = ElementCounter.multiplier(elem, _ctrl.enemy_element) * _ctrl._synergy_system.element_boost(elem)
		if em > 1.0 and _ctrl.deprived_level < 1 and _ctrl.charm_element_boost > 0.0:   # 无名虚空：元素加成护符剥离
			em += _ctrl.charm_element_boost
		if em > 1.0:
			_ctrl._eval_adv = true
			if family_lead and combo_raw >= 2:
				acc["counter_triple"] = true
		elif em < 1.0:
			_ctrl._eval_dis = true
	# 同源三连使用武器自己的专精倍率；同族混合三连固定为1.5倍；同元素共鸣不再自动必暴。
	var calib_crit: float = _ctrl.mastery.single_crit_bonus_for_source(source_id) if _ctrl.mastery != null else 0.0
	var crit_rate: float = DuelController.BALANCE.crit_chance + _ctrl._item_crit_chance_map.get(sk, _ctrl._item_crit_chance_map.get(sym.resource_path, 0.0)) + calib_crit
	var crit_mult_val := 1.0
	if raw >= 3:
		crit_mult_val = _ctrl._item_crit_map.get(sk, _ctrl._item_crit_map.get(sym.resource_path, 1.0)) + _ctrl._synergy_system.crit_bonus(sym)
	elif combo_raw >= 3:
		crit_mult_val = 1.5
	elif randf() < crit_rate:
		crit_mult_val = _ctrl._item_crit_map.get(sk, _ctrl._item_crit_map.get(sym.resource_path, 1.0)) + _ctrl._synergy_system.crit_bonus(sym)
	# 技能来源 id 形如 "skill:<id>"，不参与武器同源三连/原型/武器类型判定。
	var weapon_src: bool = source_id != "" and not source_id.begins_with("skill:")
	var source_triple: bool = raw >= 3 and weapon_src
	var archetype: int = int(_ctrl._source_archetype_map.get(source_id, WeaponData.Archetype.MEDIUM))
	var weapon_type: int = int(_ctrl._source_weapon_type_map.get(source_id, WeaponData.WeaponType.MELEE))
	var magic_triple: bool = source_triple and archetype == WeaponData.Archetype.MAGIC
	# T2 破甲护符：非穿透符号按概率直击 HP（穿透护甲；无名虚空剥夺时概率归零）——damage/special 共用
	var pierce_p: float = _ctrl.charm_pierce_chance if _ctrl.deprived_level < 1 else 0.0
	# Sprint 1A：护符/遗物钩子按列修正（pyre/dual_core/mirror/rhythm/crush/scales/innocence/silence/hero）
	var cctx: Dictionary = {"sym": sym, "elem": elem, "source_id": source_id, "kind": String(sym.kind), "em": em, "crit_mult": crit_mult_val}
	if _ctrl.charm_effects != null:
		cctx = _ctrl.charm_effects.modify_symbol_attack(cctx)
	var em_use: float = float(cctx.get("em", em))
	var crit_use: float = float(cctx.get("crit_mult", crit_mult_val))
	if sym.kind == "damage" and _ctrl.circuit_system != null and _ctrl.circuit_system.equipped.has("circuit_low_hp_crit"):
		if not bool(acc.get("_low_hp_crit_used", false)) and int(_ctrl.player_hp_max) > 0 and float(_ctrl.player_hp) <= float(_ctrl.player_hp_max) * 0.5:
			var base_cm: float = float(_ctrl._item_crit_map.get(sk, _ctrl._item_crit_map.get(sym.resource_path, 1.5))) + _ctrl._synergy_system.crit_bonus(sym)
			var cb: float = _ctrl.circuit_system.value_of("circuit_low_hp_crit", "crit_bonus")
			crit_use = maxf(crit_use, maxf(1.5, base_cm) + cb)
			acc["_low_hp_crit_used"] = true
			acc["lines"].append("⚔ 背水锐击：第 1 个有效伤害格必暴（×%.2f）" % crit_use)
	var dmg_m_use: float = float(cctx.get("dmg_mult", 1.0))
	var c_pierce_r: float = clampf(float(cctx.get("pierce_ratio", 0.0)), 0.0, 1.0)
	var c_status_m: float = float(cctx.get("status_mult", 1.0))
	var c_flat_b: float = float(cctx.get("flat_bonus", 0.0))       # Sprint 1B：血契 +7 基础攻击（默认 0 时与旧公式逐位一致）
	var c_sh_m: float = float(cctx.get("shield_mult", 1.0))         # Sprint 1B：铁壁续行护盾符号 +30%（默认 1.0）
	var aw_track: bool = _ctrl.get("_weapon_awakening") != null and _ctrl._weapon_awakening.tracking_active()
	var aw_n0: float = float(acc["dmg"]) + float(acc["special"])
	match sym.kind:
		"damage":
			var flat_d: float = flat + c_flat_b
			var bonus_d: float = flat_d - sym.base
			var dv = flat_d * mult * em_use * dmg_m_use
			if crit_use > 1.0:
				dv *= crit_use
			if source_triple and archetype == WeaponData.Archetype.LIGHT:
				dv *= 1.5
			if not _ctrl._turn_hit_used and _ctrl.charm_first_hit > 1.0 and _ctrl.deprived_level < 1:
				dv *= _ctrl.charm_first_hit
				_ctrl._turn_hit_used = true
			if not _ctrl.element_affinity.is_empty():
				var res_stacks: int = mini(2, int(_ctrl.element_affinity.get(elem, 0)))
				if res_stacks > 0:
					dv *= (1.0 + 0.15 * float(res_stacks))
			if combo_raw >= 3:
				acc["triple"] = true
			_note_damage_elem(elem)
			var e_key: String = elem if elem != "" else "none"
			var s_key: String = source_id if source_id != "" else sym.resource_path
			acc["dmg_by_elem"][e_key] = float(acc["dmg_by_elem"].get(e_key, 0.0)) + dv
			# 只读账（2026-11-29 W09）：按符号资源路径累计本轮伤害，供牌谱按符号取数。
			acc["dmg_by_sym"][String(sym.resource_path)] = float(acc["dmg_by_sym"].get(String(sym.resource_path), 0.0)) + dv
			acc["source_dmg"][s_key] = float(acc["source_dmg"].get(s_key, 0.0)) + dv
			if sym.pierce_armor or randf() < pierce_p:
				acc["pierce"] += dv
			elif source_triple and weapon_type == WeaponData.WeaponType.RANGED:
				var r_pierce: float = dv * 0.35 + dv * 0.65 * c_pierce_r
				var r_norm: float = dv - r_pierce
				acc["pierce"] += r_pierce
				acc["dmg"] += r_norm
				acc["dmg_bucket_by_elem"][e_key] = float(acc["dmg_bucket_by_elem"].get(e_key, 0.0)) + r_norm
				if weapon_src:
					acc["weapon_dmg_by_elem"][e_key] = float(acc["weapon_dmg_by_elem"].get(e_key, 0.0)) + r_norm
			elif c_pierce_r > 0.0:
				var pv: float = dv * c_pierce_r
				var nv: float = dv - pv
				acc["pierce"] += pv
				acc["dmg"] += nv
				acc["dmg_bucket_by_elem"][e_key] = float(acc["dmg_bucket_by_elem"].get(e_key, 0.0)) + nv
				if weapon_src:
					acc["weapon_dmg_by_elem"][e_key] = float(acc["weapon_dmg_by_elem"].get(e_key, 0.0)) + nv
			else:
				acc["dmg"] += dv
				acc["dmg_bucket_by_elem"][e_key] = float(acc["dmg_bucket_by_elem"].get(e_key, 0.0)) + dv
				if weapon_src:
					acc["weapon_dmg_by_elem"][e_key] = float(acc["weapon_dmg_by_elem"].get(e_key, 0.0)) + dv
			push_dmg_line(acc, sym, elem, flat_d, bonus_d, mult, em_use, dv, crit_use)
		# 2026-08-07 重构：shield/heal 不吃武器攻击力/克制/元进度——只 = 符号 base × 连线 × 暴击（治疗/护盾符号保持小值，来自技能/房奖励）
		"shield":
			var sh: float = sym.base * mult * crit_mult_val * _intent_defense_mult * c_sh_m
			acc["shield"] += sh
			# 按来源记账（表现层按格分配用；同一来源的格子公式相同，均分是精确的）
			var sh_key: String = source_id if source_id != "" else sym.resource_path
			acc["source_shield"][sh_key] = float(acc["source_shield"].get(sh_key, 0.0)) + sh
		# 治疗倍率由 BalanceConfig.heal_line_mults 配置，当前三连为 4.5 倍；
		# 2026-11-11 Step 1：倍率表移入配置，三连倍率可独立复测
		# 不吃暴击/连线精通/克制——治疗规则简单可预期；3连标记 heal_triple 供溢出转护盾
		"heal":
			var hv: float = sym.base * float(DuelController.BALANCE.heal_line_mults[mini(raw - 1, 2)]) * _intent_defense_mult
			acc["heal"] += hv
			var hl_key: String = source_id if source_id != "" else sym.resource_path
			acc["source_heal"][hl_key] = float(acc["source_heal"].get(hl_key, 0.0)) + hv
			if combo_raw >= 3:
				acc["heal_triple"] = true
		"status":
			var st_base_v: float = float(mult * crit_mult_val) * c_status_m if c_status_m != 1.0 else mult * crit_mult_val
			acc["status_stacks"][sym.status_type] = acc["status_stacks"].get(sym.status_type, 0) + st_base_v + (int(_ctrl.charm_dot_amp) if _ctrl.deprived_level < 1 else 0) + int(_ctrl._item_status_bonus.get(sk, 0) if source_id != "" else _ctrl._item_status_bonus.get(sym.resource_path, 0)) + (1 if magic_triple else 0)
		"special":
			var flat_s: float = flat + c_flat_b
			var bonus_s: float = flat_s - sym.base
			var sv = flat_s * mult * em_use * dmg_m_use
			if crit_use > 1.0:
				sv *= crit_use
			if source_triple and archetype == WeaponData.Archetype.LIGHT:
				sv *= 1.5
			if not _ctrl._turn_hit_used and _ctrl.charm_first_hit > 1.0 and _ctrl.deprived_level < 1:
				sv *= _ctrl.charm_first_hit
				_ctrl._turn_hit_used = true
			if combo_raw >= 3:
				acc["triple"] = true
			_note_damage_elem(elem)
			var e_key2: String = elem if elem != "" else "none"
			var s_key2: String = source_id if source_id != "" else sym.resource_path
			acc["dmg_by_elem"][e_key2] = float(acc["dmg_by_elem"].get(e_key2, 0.0)) + sv
			acc["dmg_by_sym"][String(sym.resource_path)] = float(acc["dmg_by_sym"].get(String(sym.resource_path), 0.0)) + sv
			acc["source_dmg"][s_key2] = float(acc["source_dmg"].get(s_key2, 0.0)) + sv
			if sym.pierce_armor or randf() < pierce_p:
				acc["pierce"] += sv
			elif source_triple and weapon_type == WeaponData.WeaponType.RANGED:
				var sr_pierce: float = sv * 0.35 + sv * 0.65 * c_pierce_r
				var sr_norm: float = sv - sr_pierce
				acc["pierce"] += sr_pierce
				acc["special"] += sr_norm
				acc["dmg_bucket_by_elem"][e_key2] = float(acc["dmg_bucket_by_elem"].get(e_key2, 0.0)) + sr_norm
				if weapon_src:
					acc["weapon_dmg_by_elem"][e_key2] = float(acc["weapon_dmg_by_elem"].get(e_key2, 0.0)) + sr_norm
			elif c_pierce_r > 0.0:
				var spv: float = sv * c_pierce_r
				var snv: float = sv - spv
				acc["pierce"] += spv
				acc["special"] += snv
				acc["dmg_bucket_by_elem"][e_key2] = float(acc["dmg_bucket_by_elem"].get(e_key2, 0.0)) + snv
				if weapon_src:
					acc["weapon_dmg_by_elem"][e_key2] = float(acc["weapon_dmg_by_elem"].get(e_key2, 0.0)) + snv
			else:
				acc["special"] += sv
				acc["dmg_bucket_by_elem"][e_key2] = float(acc["dmg_bucket_by_elem"].get(e_key2, 0.0)) + sv
				if weapon_src:
					acc["weapon_dmg_by_elem"][e_key2] = float(acc["weapon_dmg_by_elem"].get(e_key2, 0.0)) + sv
			push_dmg_line(acc, sym, elem, flat_s, bonus_s, mult, em_use, sv, crit_use)
		_: pass
	if aw_track and source_id != "":
		var aw_nd: float = (float(acc["dmg"]) + float(acc["special"])) - aw_n0
		if aw_nd > 0.0:
			if not acc.has("_aw_src_elem"):
				acc["_aw_src_elem"] = {}
			if not (acc["_aw_src_elem"] as Dictionary).has(source_id):
				acc["_aw_src_elem"][source_id] = {}
			var aw_emap: Dictionary = (acc["_aw_src_elem"] as Dictionary)[source_id]
			aw_emap[elem] = float(aw_emap.get(elem, 0.0)) + aw_nd


# 2026-11-12 Step 2：记录本回合造成伤害的元素（去重），供「每回合首次受到某元素伤害」类普通特性读取。
# W6：同时记录「是否造成过非火伤害」——火元素之外的任何伤害（含 none）都算，
# 余烬傀儡的失衡触发不再依赖 turn_damage_elems（该表跳过 none）。
func _note_damage_elem(elem: String) -> void:
	if elem != "fire":
		_ctrl.turn_damage_non_fire = true
	if elem == "none" or _ctrl.turn_damage_elems.has(elem):
		return
	_ctrl.turn_damage_elems.append(elem)


# S2：伤害分解行（§5.2 标为 P0——"爽感的一半来自看懂这一下为什么这么大"；
# 同时是 ante 调参（BALANCE.ante_act_step_hp/ATK、BALANCE.ante_room_step_hp/ATK）的唯一 debug 依据）。
# 逐符号记录「基础 × 连线 × 克制 = 小计」，回合级乘区（护符/增益/强袭）在 evaluate 汇总。
func push_dmg_line(acc: Dictionary, sym: SymbolData, elem: String, flat, bonus, mult: int, em: float, v: float, crit_mult_val: float = 1.0) -> void:
	if not acc.has("lines"):
		return
	var parts := []
	if bonus > 0:
		parts.append("基础%d(=%d+%d)" % [int(flat), int(sym.base), int(bonus)])
	else:
		parts.append("基础%d" % int(flat))
	if mult > 1:
		parts.append("连线%d" % mult)
	# S-结算核查：带元素的符号永远显式写出克制关系（含中性×1.0），让"抗性数值"不再隐形
	if elem != "none":
		if em > 1.0:
			parts.append("克制×%s" % ElementCounter.fmt_mult(em))
		elif em < 1.0:
			parts.append("抗性×%s" % ElementCounter.fmt_mult(em))
		else:
			parts.append("中性×1.0")
	var etxt = "" if elem == "none" else "·" + ElementCounter.label(elem)
	var line = "   %s %s%s  %s = %d" % [sym.label, sym.name, etxt, " × ".join(parts), int(round(v))]
	if crit_mult_val > 1.0:
		line += "（⚡暴击 ×%s）" % ElementCounter.fmt_mult(crit_mult_val)
	acc["lines"].append(line)


# T4 A3 测试接缝：是否需要在逐段回放之外再弹总伤害大数字。
# 0 段（纯破甲/空转）补总伤害；>=1 段已有逐段飘字，不再叠总伤害。
# 护甲反馈不丢：hud.release_enemy_preview() 在上游已弹
# "甲-X / 血-Y / 穿-Z" 分项（位于 release_enemy_preview 内），与此处总伤害数字职责不同。
func _should_show_total_popup(event_count: int) -> bool:
	return event_count == 0


# 结算：分四阶段（符号计数 → 防御/增益/状态 → 反制 → 攻击），接单向属性克制与强袭药剂。
# 2026-08-07：重转机制移除，单次结算（chain_mult 参数退役）
# 2026-11-08（G8）：原单函数按阶段拆分；执行顺序、RNG 调用与 await 时序与拆分前逐行一致。
func _turn_gen_now() -> int:
	if _ctrl != null and _ctrl.turn_flow != null and _ctrl.turn_flow.has_method("current_turn_gen"):
		return int(_ctrl.turn_flow.current_turn_gen())
	return 0


func evaluate() -> void:
	var tgen: int = _turn_gen_now()
	_ctrl.turn_resolved = true   # 2026-11-12 Step 3：转轮已结束，此后施加的 debuff 从下一回合起计时
	# L3 §6.1：敌人蓄力重击时，本回合防御/治疗符号收益提升（看意图改按停目标）。
	_intent_defense_mult = HEAVY_INTENT_DEFENSE_MULT if String(_ctrl.enemy_intent.get("type", "")) == "heavy" else 1.0
	var acc := _new_acc()
	_reset_turn_state()
	# Sprint 1A：转轮停定后、主结算前钩子（迷宫回声改判可先于失谐判定修正格子；碎镜折射预计算）
	if _ctrl.charm_effects != null:
		_ctrl.charm_effects.on_pre_resolve_spin(_ctrl.grid)
	# N-04：每次结算从干净跳过标志起步（演出中按回车置位，只作用本回合）。
	_ctrl.presentation_skip = false
	# N-03：每次结算都从干净账本起步（含 free_spin 重转），避免上一回合的分解值残留。
	if _ctrl.damage_preview != null:
		_ctrl.damage_preview.reset(_ctrl.turn_count)
	# N-03：记录玩家整段结算链出手前的敌人真实 HP/护甲快照（含破甲/核爆/爆发/血锁）。
	# 账本的唯一产出点在 _capture_enemy_preview —— 用 before/after 真实差，保证「预览 = 结算」。
	var enemy_hp_before: int = int(_ctrl.enemy_hp)
	var enemy_armor_before: int = int(_ctrl.enemy_armor)
	# T4：伤害表现账本从本回合真实起始 HP 开局（不与 damage_preview 混用，二者职责不同）。
	_ctrl.damage_ledger.begin(int(_ctrl.turn_count), enemy_hp_before)
	# 2026-11-16 顺序优化：结算与表现彻底分离。
	# 先跑完全部结算（不产生任何飘字/等待），再交给 _present_turn 按「读格 → 攻击齐亮」回放。
	# 三连/连线倍率依赖整行，必须先算完才知道每格的分量，所以只能「先算后放」。
	# W4（2026-12-06）：同调失谐——本轮 SPIN 的全部收益无效（W0 §4 无效域）。
	# 判断读停轮后的真实 grid（resource_path 三列相同且非 MISS/废铁/金币）。
	# ⚠ 跳过的是「收益阶段」，回合收口（tick/DoT 计时/机制回调/血锁）仍必须执行，见 _detune_turn。
	var detuned: bool = bool(_ctrl.pending_attune) and not TripleRule.is_valid_triple(_ctrl.grid, _ctrl.grid_elem)
	# W5：干扰生效读数（同调=本轮限制真正落到结算；混乱=标记列进入结算）。
	if _ctrl._telemetry != null:
		if bool(_ctrl.pending_attune):
			_ctrl._telemetry.on_interf_applied("attune")
			_ctrl._telemetry.on_attune_result(not detuned)
		if int(_ctrl.pending_confuse_reel) >= 0:
			_ctrl._telemetry.on_interf_applied("confuse")
	# 阶段 6 / F0 0-D：P3 失败无效域——勇者的阴影进入 P3 后，未达成和解条件
	#（有效三连 / 治疗符号 / 恢复·净化消耗品）时本次 SPIN 新产生的收益无效；
	# 满足任一和解条件则不进入失败域（正常结算后由 on_turn_resolved 统一和解）。
	# 与同调失谐共用 `_phase_turn_close` 收口（tick_buffs / debuff 计时 / on_turn_resolved / 血锁 / DoT 照常）。
	var p3_failed: bool = bool(_ctrl.current_gimmick != null
		and _ctrl.current_gimmick.has_method("p3_finale_active")
		and bool(_ctrl.current_gimmick.p3_finale_active(_ctrl)))
	if p3_failed:
		acc["p3_failed"] = true
	var counts := {}
	var settle_t0 := Time.get_ticks_usec()
	if detuned:
		_detune_turn(acc)
	elif p3_failed:
		_p3_fail_turn(acc)
	else:
		counts = _phase_symbols(acc)
		if _ctrl.charm_effects != null:
			_ctrl.charm_effects.apply_mirror_refraction(acc)   # Sprint 1A：碎镜废铁折射收益并入本回合 acc
		_phase_defense(acc)
		_update_ward_element()
		_phase_counter(counts, acc)
		_apply_patterns(acc)
		if _ctrl.get("_weapon_awakening") != null:
			_ctrl._weapon_awakening.apply_turn(acc)
		_apply_circuits(acc, counts)   # G4-3/G4-6：本局回路（牌谱后、攻击前，读本回合已收集事件）
		_phase_skill_levers(counts, acc)   # Sprint 3B：落线技能的转轮战术杠杆（Rare/Epic 数据驱动）
		_phase_attack(counts, acc)
		_phase_migrated_status(acc)   # T3-1：已迁移武器在此（已造成伤害后）按概率挂状态；未迁移武器无操作
		_phase_skill_status(acc)      # T3-H：技能命中赋状态，每技能每 SPIN 至多一次
		if _ctrl.charm_effects != null:
			# Sprint 1A：普通伤害清甲跨 0 检测（三连破甲已在 on_counter 触发并由单次标记去重）
			if enemy_armor_before > 0 and int(_ctrl.enemy_armor) <= 0:
				_ctrl.charm_effects.notify_armor_broken_once()
			_ctrl.charm_effects.on_after_spin_damage({
				"total_damage": int(acc.get("total_damage", 0)),
				"shield": float(acc.get("shield", 0.0)),
				"heal": float(acc.get("heal", 0.0)),
				"shield_gain": int(acc.get("shield_gain", 0)),
				"heal_gain": int(acc.get("heal_gain", 0)),
				"triple": bool(acc.get("triple", false)),
				"trash_count": _charm_trash_count(),
				"empty_spin": (int(acc.get("total_damage", 0)) <= 0 and int(acc.get("shield_gain", 0)) <= 0 and int(acc.get("heal_gain", 0)) <= 0),
			})
	if presentation_timing_enabled:
		var settle_usec := Time.get_ticks_usec() - settle_t0
		presentation_settlement_usec_turn = settle_usec
		presentation_settlement_usec_room += settle_usec
		presentation_settlement_usec_run += settle_usec
	else:
		presentation_settlement_usec_turn = 0
	# N-03：玩家结算链全部结束（含 hp_floor 血锁收口）后，写入敌人侧分解账本。
	_capture_enemy_preview(enemy_hp_before, enemy_armor_before)
	# N-03：结算值已落地，但命中帧前先压幽灵快照（显示旧 HP/护甲），命中帧才切真实值。
	_ctrl.hud.hold_enemy_preview()
	# T3-3 C 轮：结算完成、表现回放之前落只读快照（duplicate(true)，表现层改动不回写）。
	_ctrl.last_settlement_acc = acc.duplicate(true)
	if _ctrl.get("_unlock_system") != null:
		_ctrl._unlock_system.on_turn_settled(acc)
	await _present_turn(acc, counts)
	if _ctrl.in_loadout or _turn_gen_now() != tgen:
		return


# G7-D Step 5：shield_gain / heal_gain / heal_overflow_shield 只供底部反馈报「真实落地」数值，
# 不参与结算；结算仍读 shield / heal 原字段。
func _new_acc() -> Dictionary:
	return { "dmg": 0, "shield": 0, "heal": 0, "status_stacks": {}, "special": 0, "lines": [], "pierce": 0.0, "counter_triple": false, "triple": false, "heal_triple": false, "element_resonance": false,
		"shield_gain": 0, "heal_gain": 0, "heal_overflow_shield": 0,
		# 2026-11-15 转轮凑牌 Step 2：按元素拆分的结构化累计，供牌谱效果运算。
		# dmg_by_elem      = 该元素本轮造成的总伤害（含穿透），用于「某元素伤害 +X%」
		# dmg_bucket_by_elem = 其中真正进了 acc["dmg"] 的部分，用于「某元素伤害转穿透」
		"dmg_by_elem": {}, "dmg_bucket_by_elem": {}, "source_dmg": {},
		# 2026-11-29 W09：按符号资源路径的只读账（含穿透），仅供 band 效果按符号取数，
		# 不参与其它结算；现有聚合字段口径不变。
		"dmg_by_sym": {},
		# 2026-11-29 T08/T09 修正：武器「普通伤害」只读账（只记真正进 acc["dmg"]/acc["special"]
		# 的份额，不含穿透与已转穿透部分；技能、精华、金币、MISS、废铁不入账）。
		# 清零时机与 dmg_by_elem 相同（每回合 _new_acc 新建）；不参与任何现有结算。
		"weapon_dmg_by_elem": {},
		# 2026-11-16 顺序优化：按来源记账，供「按格子从左到右」逐格播报。
		# 只用于表现分配，不参与任何结算；聚合字段（shield/heal/dmg）仍是唯一口径。
		"source_heal": {}, "source_shield": {},
		"gold_gain": 0, "total_damage": 0, "elem_tag": "",
		"charm_shield": 0, "charm_heal": 0,
		# 无格子归属的飘字（增益授予 / 元素爆发）：结算时入队，播报时按阵营统一发出，
		# 避免它们在"读格"之前就弹出来打乱顺序。
		"pending_player_pops": [], "pending_enemy_pops": [], "pending_banners": [] }


# N-03：玩家结算链全部跑完后，用「结算前快照 vs 结算后真实值」写入敌人侧只读账本。
# 分解口径：
#   护甲损失 = 结算前护甲 - 结算后护甲（涵盖非穿透吃甲 + 整段清甲，不重算）
#   HP 损失  = 结算前 HP - 结算后 HP - 穿透伤害（非穿透溢出部分）
#   穿透伤害 = apply_enemy_damage 顺带记的 pierce 累加（直击 HP，不吃甲）
# 三项均为真实结算差，UI 只读展示；血锁（hp_floor）已包含在 after 里，故预览永远与最终一致。
func _capture_enemy_preview(hp_before: int, armor_before: int) -> void:
	var pv = _ctrl.damage_preview
	if pv == null:
		return
	var armor_after: int = max(0, int(_ctrl.enemy_armor))
	var hp_after: int = max(0, int(_ctrl.enemy_hp))
	var armor_loss: int = max(0, armor_before - armor_after)
	var hp_lost_total: int = max(0, hp_before - hp_after)
	var pierce: int = _turn_enemy_pierce_damage
	var hp_loss_normal: int = max(0, hp_lost_total - pierce)
	pv.enemy_hp_before = hp_before
	pv.enemy_armor_before = armor_before
	pv.enemy_armor_loss = armor_loss
	pv.enemy_hp_loss = hp_loss_normal
	pv.enemy_pierce_damage = pierce

func _reset_turn_state() -> void:
	_popup_fired_this_turn = false
	_pending_defense_charms = []
	_pending_damage_charms = []
	_charm_pulsed_this_turn = false
	_ctrl._eval_adv = false
	_ctrl._eval_dis = false
	_ctrl._turn_hit_used = false   # 碎片王冠（信物）：每回合首击标记重置
	_ctrl.turn_damage_elems.clear()  # 2026-11-12 Step 2：本回合伤害元素记录（余烬傀儡等读取）
	_ctrl.turn_damage_non_fire = false   # W6：非火伤害记录每回合重置（余烬傀儡失衡）
	_turn_armor_cleared = 0
	_turn_counter_burst = 0
	_turn_enemy_armor_consumed = 0
	_turn_enemy_pierce_damage = 0
	_turn_enemy_hp_direct = 0
	_migrated_status_done.clear()   # T3-1：每回合（含 free_spin）重新允许每把武器判定一次
	_skill_status_done.clear()      # T3-H：每 SPIN 重新允许每个技能命中赋状态一次
	if _ctrl != null:
		_ctrl._pattern_enemy_atk_mult = 1.0   # W02 的敌方攻击乘区每回合重置


# —— 阶段 1：符号计数与贡献（含增益/金币符号）——
func _phase_symbols(acc: Dictionary) -> Dictionary:
	_ctrl.hud._clear_turn_feedback()

	# 符号族统计连线总数，第四项按来源记录格数；来源不拆散同族三连。
	# T30：冻结列（失效格）不参与计数——不匹配、不结算、无攻击
	var counts = {}
	for p in _ctrl.PAYLINES[0]:
		if p[0] in _ctrl.frozen_cols:
			continue
		# W3（2026-12-06）：锁轮列组合无效——不进 counts（三连/共鸣/核爆/回路/牌谱全不参与），
		# 单格基础收益在计数循环后单独补发（见下方「锁轮基础通道」）。
		if p[0] in _ctrl.lock_cols:
			continue
		# W4（2026-12-06）：混乱列的攻击类符号不进 counts——不伤害 Boss、不参与三连/共鸣/
		# 命中赋状态/牌谱/回路；反噬自伤在 counts 建完后单独结算（_phase_confuse）。
		# 非攻击符号（治疗/护盾/增益/金币）不受影响，照常留在 counts 正常生效。
		if p[0] in _ctrl.confused_cols:
			var csym: SymbolData = _ctrl.grid[p[0]][p[1]]
			if csym != null and String(csym.kind) in ["damage", "special"]:
				continue
		var sym: SymbolData = _ctrl.grid[p[0]][p[1]]
		var elem: String = _ctrl.grid_elem[p[0]][p[1]]
		var src := ""
		if _ctrl.grid_src.size() > p[0] and _ctrl.grid_src[p[0]].size() > p[1]:
			src = String(_ctrl.grid_src[p[0]][p[1]])
		var key: String = sym.resource_path + "|" + elem
		if not counts.has(key):
			counts[key] = [sym, elem, 0, {}]
		counts[key][2] += 1
		counts[key][3][src] = int(counts[key][3].get(src, 0)) + 1
	# 同元素3格 = 元素共鸣：连线伤害 ×1.15 共鸣增伤，并强化本回合已有状态，不替代同源/同族三连。
	_ctrl._elem_triple = false
	var elem_total := {}
	for key in counts:
		var e: String = counts[key][1]
		if e != "none":
			elem_total[e] = elem_total.get(e, 0) + counts[key][2]
	for e in elem_total:
		if elem_total[e] >= 3:
			_ctrl._elem_triple = true
			break
	if _ctrl._elem_triple:
		acc["element_resonance"] = true
		_ctrl.hud._log("✦ 元素共鸣：同元素3格，共鸣增伤 ×1.15；本回合状态+1")
	# Phase C：先结算 buff 符号（本回合即生效，命中当回合就吃到增益）
	for key in counts:
		var s: SymbolData = counts[key][0]
		if s.kind != "buff":   # trash/MISS(同为 kind=trash) 一律跳过
			continue
		grant_buff(s, counts[key][2], acc)
	# 金币符号（常驻）：落在线上的金币直接转化为金币资源，不造成任何伤害
	for key in counts:
		var s: SymbolData = counts[key][0]
		if s == DuelController.GOLD_SYMBOL:
			var g = DuelController.BALANCE.gold_per_coin * counts[key][2]
			if g > 0:
				_ctrl.gold += g
				_ctrl.hud._log("💰 金币 +%d" % g)
				# 只记账，飘字留给 _present_turn 按格子顺序播报
				acc["gold_gain"] = int(acc.get("gold_gain", 0)) + g
	# 每个来源分别结算自身格数，同族总数只负责连线、三连和克制核爆判定。
	for key in counts:
		var s: SymbolData = counts[key][0]
		var elem: String = counts[key][1]
		var c: int = counts[key][2]
		if s.kind == "trash" or s.kind == "buff" or s == DuelController.GOLD_SYMBOL:
			continue
		if s.kind == "special" and c < 1:
			continue
		var first_source := true
		for src in counts[key][3]:
			var source_count: int = int(counts[key][3][src])
			_ctrl.mastery.note_settle(s.resource_path, String(src))
			contribute(s, source_count, acc, elem, String(src), c, first_source)
			first_source = false

	# —— W3（2026-12-06）：锁轮基础通道 ——
	# 锁轮列不进 counts（组合无效），但单格基础收益照常：攻击/特殊/护盾/治疗/状态走
	# contribute(sym,1,acc,elem,src,1,false)（raw=1 / family_raw=1 / family_lead=false →
	# 不触发三连/克制核爆）；buff 走 grant_buff(sym,1)；金币按单枚入账；trash/MISS 跳过。
	# 放在 counts 结算之后：正常攻击先吃「首击护符」等一次性加成，锁轮列只拿纯基础值。
	for col in _ctrl.lock_cols:
		if col < 0 or col >= _ctrl.grid.size() or _ctrl.grid[col].is_empty():
			continue
		var lsym: SymbolData = _ctrl.grid[col][0]
		if lsym == null or String(lsym.kind) == "trash":
			continue
		var lelem := "none"
		if _ctrl.grid_elem.size() > col and not _ctrl.grid_elem[col].is_empty():
			lelem = String(_ctrl.grid_elem[col][0])
		var lsrc := ""
		if _ctrl.grid_src.size() > col and not _ctrl.grid_src[col].is_empty():
			lsrc = String(_ctrl.grid_src[col][0])
		if lsym == DuelController.GOLD_SYMBOL:
			var lg: int = int(DuelController.BALANCE.gold_per_coin)
			if lg > 0:
				_ctrl.gold += lg
				_ctrl.hud._log("💰 金币 +%d（锁轮列，仅基础格）" % lg)
				acc["gold_gain"] = int(acc.get("gold_gain", 0)) + lg
			continue
		if String(lsym.kind) == "buff":
			grant_buff(lsym, 1, acc)
			continue
		# W4：混乱列的攻击符号不提供基础收益（自伤由 _phase_confuse 结算，不能既打 Boss 又反噬）。
		if col in _ctrl.confused_cols and String(lsym.kind) in ["damage", "special"]:
			continue
		_ctrl.mastery.note_settle(lsym.resource_path, lsrc)
		contribute(lsym, 1, acc, lelem, lsrc, 1, false)
	# W4（2026-12-06）：混乱反噬——被标记列的攻击符号转为玩家自伤。
	_phase_confuse(acc)
	# 2026-11-12 Step 1：反噬判定——连续使用上一回合出现过的符号时记小额代价（每回合最多一次）。
	# 只读本回合停轮结果，不消耗 RNG；未挂反噬时仅更新「上一回合符号」记录。
	if _ctrl.debuffs != null:
		var turn_syms: Array[String] = []
		for key in counts:
			var s: SymbolData = counts[key][0]
			if s.kind == "trash" or s == DuelController.GOLD_SYMBOL:
				continue
			var p: String = s.resource_path
			if not turn_syms.has(p):
				turn_syms.append(p)
		_ctrl.debuffs.note_turn_symbols(_ctrl, turn_syms)
	return counts


# W4（2026-12-06）：混乱反噬（W0 §5 冻结值）。
# 基数 = 该格「当前面板基础攻击」：来源武器面板值 _weapon_power_map[source_key(path, src)]，
# 取不到回落 sym.base；不含连线/暴击/元素/护符/牌谱/回路/强袭/核爆。
# 自伤 = round(base × 0.5)，单次上限 max(1, round(maxHP × 8%))；护盾可挡；钳 1 HP，不致死。
func _phase_confuse(acc: Dictionary) -> void:
	var total_dealt := 0
	for col in _ctrl.confused_cols:
		if col < 0 or col >= _ctrl.grid.size() or _ctrl.grid[col].is_empty():
			continue
		var sym: SymbolData = _ctrl.grid[col][0]
		if sym == null or not (String(sym.kind) in ["damage", "special"]):
			continue
		var src := ""
		if _ctrl.grid_src.size() > col and not _ctrl.grid_src[col].is_empty():
			src = String(_ctrl.grid_src[col][0])
		var sk := ReelSystem.source_key(sym.resource_path, src)
		var panel := float(_ctrl._weapon_power_map.get(sk, _ctrl._weapon_power_map.get(sym.resource_path, 0.0)))
		var base: float = panel if panel > 0.0 else float(sym.base)
		var dmg := int(round(base * CONFUSE_SELF_RATIO))
		if dmg <= 0:
			continue
		var cap := int(maxf(1.0, round(float(_ctrl.player_hp_max) * CONFUSE_CAP_PCT)))
		dmg = mini(dmg, cap)
		var blocked: int = mini(int(_ctrl.player_shield), dmg)
		_ctrl.player_shield -= blocked
		if int(_ctrl.player_shield) <= 0:
			_ctrl.ward_element = "none"   # Sprint 2C：自伤打空护盾同步清守护
		var dealt: int = dmg - blocked
		if dealt > 0:
			_ctrl.player_hp = maxi(1, int(_ctrl.player_hp) - dealt)   # 钳 1 HP：混乱永不致死
		total_dealt += dealt
		var text := "💫 自伤 -%d" % dealt if dealt > 0 else "💫 混乱（盾挡 %d）" % blocked
		(acc["pending_player_pops"] as Array).append({"text": text, "color": Palette.POP_DAMAGE})
		_ctrl.hud._log("💫 混乱：第 %d 列攻击符号反噬，自伤 %d（盾挡 %d，上限 %d）" % [col + 1, dmg, blocked, cap])
	acc["confuse_self_damage"] = int(acc.get("confuse_self_damage", 0)) + total_dealt
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_confuse_self_damage(total_dealt)
		_ctrl._telemetry.sample_player_hp(int(_ctrl.player_hp), int(_ctrl.player_hp_max))


# 转轮凑牌：四轨判定（2026-11-15 Step 2；2026-11-30 增加异常轨 U）。
#   weapon_public（G01–G03）+ weapon_attack（W）只读武器牌；
#   skill_support（T）恰好一张技能牌 + 两张武器牌；
#   anomaly（U）读 all_cards 且 allow_invalid=true，先于 W/T 裁决，命中即抑制 W/T/签名。
# 每轨独立，各自每回合最多一条；所有效果写进累计器，不重算符号。
func _apply_patterns(acc: Dictionary) -> void:
	if _ctrl == null or _ctrl._pattern_system == null:
		return
	var all_cards: Array = PATTERN_MATCHER.cards_from_grid(_ctrl)
	var weapon_cards: Array = []
	var skill_cards: Array = []
	for c in all_cards:
		if not bool(c.get("valid", true)):
			continue
		var k := String(c.get("source_kind", "resource"))
		if k == "weapon":
			weapon_cards.append(c)
		elif k == "skill":
			skill_cards.append(c)

	# —— 回合开始前的敌人状态快照（2026-12-01）——
	# enemy_status_pending 记录「本回合（含本次结算）新挂、尚未到期」的层数；
	# 相减即回到本回合开始前的层数，供签名规则级 enemy_status_min 与毒后之刺读取。
	# 本回合新上的毒绝不能反向满足签名条件（例：先上毒再结算不触发 SIG_W03_VENOMQUEEN）。
	var turn_start_status: Dictionary = {}
	for st in _ctrl.enemy_status.keys():
		var pre := int(_ctrl.enemy_status[st]) - int(_ctrl.enemy_status_pending.get(st, 0))
		if pre > 0:
			turn_start_status[String(st)] = pre

	# —— 通用牌型与解锁集（U 轨道也要用同一份解锁集）——
	var m: Dictionary = PATTERN_MATCHER.match(weapon_cards)
	acc["pattern_match"] = m
	var ids: Array = []
	for p in m["patterns"]:
		ids.append(String(p.get("id", "")))
	var loadout: Array = _ctrl.selected_loadout.duplicate()
	# Sprint 2A：本房已使用的元素精华（room_element_mult）也提供 element:<x> 解锁标签（对应 essence 路径本身带 element 字段）。
	var ess_map := {"fire": "fire_essence", "ice": "ice_essence", "poison": "poison_essence",
		"light": "light_essence", "dark": "dark_essence"}
	for ek in ["fire", "ice", "poison", "light", "dark"]:
		if bool(_ctrl.room_element_mult.get(ek, false)):
			var ep := "res://resources/consumables/%s.tres" % String(ess_map[ek])
			if ResourceLoader.exists(ep):
				loadout.append(ep)
	var unlocked_weapon: Array = _ctrl._pattern_system.unlocked_patterns(loadout, _ctrl._pattern_tag_of)
	acc["patterns_universal"] = _ctrl._pattern_system.resolve_universal(ids, unlocked_weapon)

	# —— 异常赛道（U）：必须先于 W/T 裁决 ——
	# U 命中 → 本回合所有武器牌谱、技能术式、签名追加一律抑制；
	# 但基础符号结算、G01–G03、金币基础收益、状态概率、回路已在别处/之后继续。
	# 抑制在牌谱层完成，不在具体 U 效果里事后撤回（U 效果看不到 W/T 结果）。
	var u_pool: Array = _pick_track(unlocked_weapon, "anomaly")
	var u_pick = null
	if not u_pool.is_empty():
		var u_hits: Array = PATTERN_MATCHER.match_rules(all_cards, u_pool, true)
		u_pick = _ctrl._pattern_system.resolve_equipment(u_hits, u_pool)
	if u_pick != null:
		acc["pattern_anomaly"] = String(u_pick.id)
		acc["pattern_weapon"] = ""
		acc["pattern_skill"] = ""
		acc["pattern_signature"] = ""
		var u_assign: Array = PATTERN_MATCHER.solve_rule_assignment(
			all_cards, u_pick.match_rule, true)
		if _ctrl.hud != null:
			_ctrl.hud._log("🗂 异常牌谱 %s %s（W/T/签名本回合抑制）" % [
				String(u_pick.id), String(u_pick.name)])
			acc["pending_banners"].append({"text": "%s %s %s%s" % [
				String(u_pick.icon), String(u_pick.id), String(u_pick.name),
				_banner_cells(u_assign)],
				"color": Palette.POP_GOLD})
		PATTERN_EFFECTS.apply(acc, u_pick, {"ctrl": _ctrl, "assignment": u_assign})
		# U 抑制了 W/T，但常驻面板仍要刷新（与未命中回合同源）。
		if _ctrl.hud != null:
			_ctrl.hud.update_pattern_tray(
				_build_tray_entries(all_cards, weapon_cards, unlocked_weapon, acc))
		return

	# —— 武器轨 ——
	var w_pool: Array = _pick_track(unlocked_weapon, "weapon_attack")
	var w_hits: Array = PATTERN_MATCHER.match_rules(weapon_cards, w_pool)
	var w_pick = _ctrl._pattern_system.resolve_equipment(w_hits, w_pool)
	if w_pick != null:
		# 签名：修改所属基础牌谱的效果参数；须三选一习得 + 携带专属武器(key_paths) + 牌型满足才生效（2026-11-19 恢复签名语义）
		var all_equip: Array = loadout.duplicate()
		all_equip.append_array(_ctrl.selected_charms)
		all_equip.append_array(_ctrl.run_relics)   # L2-E：遗物也参与签名牌谱解锁判定（拥有即生效）
		# 2026-11-19：签名全解锁，不再传 learned；带专属武器+牌型即自动生效
		var sig = _ctrl._pattern_system.find_signature(
			String(w_pick.id), all_equip, weapon_cards, turn_start_status)
		acc["pattern_weapon"] = String(w_pick.id)
		acc["pattern_equipment"] = String(w_pick.id)   # 兼容既有断言与展示
		acc["pattern_signature"] = String(sig.id) if sig != null else ""
		if _ctrl.hud != null:
			var sig_txt := ""
			if sig != null:
				sig_txt = "·%s" % String(sig.name)
			_ctrl.hud._log("🗂 武器牌谱 %s %s%s" % [
				String(w_pick.id), String(w_pick.name), sig_txt])
			# 中频高潮：频率固定后靠这一下撑分量，签名用金色区分
			var icon := String(sig.icon) if sig != null else String(w_pick.icon)
			var banner_color := Palette.POP_DAMAGE if sig == null else Palette.POP_GOLD
			# 入队，播报最开始统一放出（避免在"读格"之前抢跑）
			var w_assign: Array = PATTERN_MATCHER.solve_rule_assignment(
				weapon_cards, w_pick.match_rule)
			acc["pending_banners"].append({"text": "%s %s %s%s%s" % [
				icon, String(w_pick.id), String(w_pick.name), sig_txt,
				_banner_cells(w_assign)], "color": banner_color})
		PATTERN_EFFECTS.apply(acc, sig if sig != null else w_pick,
			{"ctrl": _ctrl, "enemy_status_at_turn_start": turn_start_status})

	# —— 技能轨：恰好 1 技能 + 2 武器 ——
	if skill_cards.size() == 1 and weapon_cards.size() == 2:
		var skill_load: Array = _ctrl.selected_skills.duplicate()
		var unlocked_skill: Array = _ctrl._pattern_system.unlocked_patterns(skill_load, _ctrl._pattern_tag_of)
		var t_pool: Array = _pick_track(unlocked_skill, "skill_support")
		if not t_pool.is_empty():
			var t_hits: Array = PATTERN_MATCHER.match_rules(all_cards, t_pool)
			var t_pick = _ctrl._pattern_system.resolve_equipment(t_hits, t_pool)
			# T03 满血时不激活，避免出现「治疗 +25% 但没得治」的无效候选
			if t_pick != null and String(t_pick.effect_id) == "recovery_support" \
					and int(_ctrl.player_hp) >= int(_ctrl.player_hp_max):
				t_pick = null
			if t_pick != null:
				acc["pattern_skill"] = String(t_pick.id)
				if _ctrl.hud != null:
					_ctrl.hud._log("🗂 技能术式 %s %s" % [String(t_pick.id), String(t_pick.name)])
					var t_color: Color = Palette.POP_SHIELD
					if String(t_pick.effect_id) == "recovery_support":
						t_color = Palette.POP_HEAL
					elif String(t_pick.effect_id) == "power_support":
						t_color = Palette.POP_BUFF
					acc["pending_banners"].append({"text": "%s %s %s%s" % [
						String(t_pick.icon), String(t_pick.id), String(t_pick.name),
						_banner_cells(PATTERN_MATCHER.solve_rule_assignment(
							all_cards, t_pick.match_rule))], "color": t_color})
				PATTERN_EFFECTS.apply(acc, t_pick, {"ctrl": _ctrl})

	# 常驻面板：本回合可用牌谱与组件状态（§9.1 两分区）
	if _ctrl.hud != null:
		_ctrl.hud.update_pattern_tray(_build_tray_entries(all_cards, weapon_cards, unlocked_weapon, acc))

	# 牌谱新增的状态层在这里落地（_phase_defense 已经跑过，不能复用 status_stacks）
	for st in acc.get("pattern_status", {}).keys():
		var n := int(acc["pattern_status"][st])
		if n > 0:
			_ctrl.add_enemy_status(st, n)
	# 牌谱消耗的状态层（2026-12-01，SIG_W03_VENOMQUEEN）：回合同样在这里落地，
	# 扣到 0 为止，绝不出现负层；扣减不走 add_enemy_status（它只接受正数）。
	for st in acc.get("pattern_status_consume", {}).keys():
		var take := int(acc["pattern_status_consume"][st])
		if take <= 0:
			continue
		var key := String(st)
		var left := maxi(0, int(_ctrl.enemy_status.get(key, 0)) - take)
		if left > 0:
			_ctrl.enemy_status[key] = left
		else:
			_ctrl.enemy_status.erase(key)
	# Sprint 1B：本回合有真实牌谱/术式触发时通知护符（cinder_heart 与三连共享每回合首次去重）
	if _ctrl.charm_effects != null:
		var has_pat: bool = not (m.get("patterns", []) as Array).is_empty() \
			or String(acc.get("pattern_weapon", "")) != "" \
			or String(acc.get("pattern_skill", "")) != "" \
			or String(acc.get("pattern_anomaly", "")) != ""
		if has_pat:
			_ctrl.charm_effects.on_pattern_triggered()


# 停轮后横幅的「哪三格」尾缀：本行实际分配到的符号名，按条件顺序拼接。
# 2026-12-03：删除第三格预览后，横幅是停轮前唯一自动信息之后的落点，必须让玩家
# 看得出这一步由哪三格凑成、触发了什么。拿不到完整分配时返回空串，横幅保持原格式。
static func _banner_cells(assignment: Array) -> String:
	if assignment.is_empty():
		return ""
	var names: Array[String] = []
	for c in assignment:
		if not (c is Dictionary):
			return ""
		var sym = (c as Dictionary).get("sym")
		if sym == null:
			return ""
		var nm := String(sym.name)
		if nm == "":
			return ""
		names.append(nm)
	return "｜" + "·".join(names)


# G4-3：本局回路结算。读本回合已收集的原始事件（三连/状态/破甲），按回路声明赔付。
# 位置在牌谱之后、攻击之前（G4-1 契约插入点）。回路只响应原始事件，不响应自己的追加结果
# ——应用赔付时用 begin_resolve/end_resolve 防递归。
func _apply_circuits(acc: Dictionary, counts: Dictionary) -> void:
	var c = _ctrl.circuit_system
	if c == null:
		return
	c.reset_spin()   # 每 SPIN 重置回路的每SPIN上限计数
	# 原始事件→回路触发事件（与 CircuitSystem.DEFINITIONS 的 event 字段对应）
	if acc.get("triple", false) or acc.get("counter_triple", false) or acc.get("heal_triple", false):
		_apply_circuit_fired(c.try_trigger("triple"), acc, "triple")
	if not acc.get("status_stacks", {}).is_empty():
		_apply_circuit_fired(c.try_trigger("status_applied"), acc, "status_applied")
	if acc.get("armor_broken", false):
		_apply_circuit_fired(c.try_trigger("armor_break"), acc, "armor_break")
	# G4-6 新增三事件（覆盖牌型/元素/资源三类组合条件）
	if _has_pair_damage(counts) and not acc.get("triple", false) and not acc.get("counter_triple", false):
		_apply_circuit_fired(c.try_trigger("pair"), acc, "pair")
	if _has_three_colors(counts):
		_apply_circuit_fired(c.try_trigger("tri_color"), acc, "tri_color")
	if float(acc.get("dmg", 0.0)) > 0.0 and float(acc.get("shield", 0.0)) > 0.0:
		_apply_circuit_fired(c.try_trigger("damage_and_shield"), acc, "damage_and_shield")
	# Sprint 3A：新 6 回路事件源 + 连捷节拍旗标
	if (acc.get("triple", false) or acc.get("counter_triple", false) or acc.get("heal_triple", false)) and _ctrl.reel_controls.has("triple_tempo"):
		_ctrl.set("triple_tempo_pending", true)
	if _is_cross_elem_pattern(acc):
		_apply_circuit_fired(c.try_trigger("cross_elem"), acc, "cross_elem")
	var st_sum: int = int(_ctrl.enemy_status.get("burn", 0)) + int(_ctrl.enemy_status.get("poison", 0)) + int(_ctrl.enemy_status.get("frost", 0))
	if st_sum >= 6:
		_apply_circuit_fired(c.try_trigger("status_burst"), acc, "status_burst")
	if _has_multi_weapon_sources(counts):
		var mw_ratio: float = c.value_of("circuit_multi_weapon", "ratio") if c.equipped.has("circuit_multi_weapon") else 0.0
		var fired_mw: Array = c.try_trigger("multi_weapon")
		if not fired_mw.is_empty():
			acc["multi_weapon_ratio"] = float(acc.get("multi_weapon_ratio", 0.0)) + mw_ratio
			acc["lines"].append("🔁 双兵共鸣：常规伤害 +%d%%" % int(round(mw_ratio * 100.0)))


# 恰好一对同族伤害（某 damage 符号族恰 2 格，且存在另一不同的有效符号族；不与三连共存）。
func _is_cross_elem_pattern(acc: Dictionary) -> bool:
	var pid := String(acc.get("pattern_weapon", ""))
	return ["W08", "W10", "W11", "W12", "W13", "W14"].has(pid)


func _has_multi_weapon_sources(counts: Dictionary) -> bool:
	if _ctrl.circuit_system == null or not _ctrl.circuit_system.equipped.has("circuit_multi_weapon"):
		return false
	var w_ids: Array = []
	for wp in _ctrl.selected_loadout:
		var wid: String = String(wp).get_file().get_basename()
		if wid != "" and not w_ids.has(wid):
			w_ids.append(wid)
	if w_ids.size() < 2:
		return false
	var hit := {}
	for key in counts:
		var d: Array = counts[key]
		if String(d[0].kind) == "trash":
			continue
		var srcs: Dictionary = d[3]
		for src_k in srcs.keys():
			if w_ids.has(String(src_k)):
				hit[String(src_k)] = true
	return hit.size() >= 2


func _has_pair_damage(counts: Dictionary) -> bool:
	var pair_family := ""
	for key in counts:
		var d: Array = counts[key]
		if String(d[0].kind) != "damage" or int(d[2]) != 2:
			continue
		pair_family = String(key)
		break
	if pair_family.is_empty():
		return false
	for key in counts:
		var d: Array = counts[key]
		if String(key) != pair_family and int(d[2]) >= 1:
			return true
	return false


# 三列三种不同有效元素（方案 §12.2 异色协奏；ROELS=3）。
func _has_three_colors(counts: Dictionary) -> bool:
	var elems := {}
	var total := 0
	for key in counts:
		var d: Array = counts[key]
		var e: String = String(d[1])
		if e == "none":
			continue
		elems[e] = true
		total += int(d[2])
	return elems.size() >= 3 and total >= 3


func _apply_circuit_fired(ids: Array, acc: Dictionary, event: String) -> void:
	if ids.is_empty() or _ctrl.circuit_system == null:
		return
	var c = _ctrl.circuit_system
	c.begin_resolve()
	for id in ids:
		var def: Dictionary = c.definition(id)
		var payout: String = String(def.get("payout", ""))
		match payout:
			"bonus_damage":
				var cb_val: float = c.value_of(id, "bonus", CIRCUIT_BONUS_DAMAGE)
				acc["dmg"] = float(acc.get("dmg", 0.0)) + cb_val
				acc["lines"].append("🔁 %s 回响 +%d 伤害" % [String(def.get("name", "回路")), int(cb_val)])
			"extra_stack":
				var stacks: Dictionary = acc.get("status_stacks", {})
				var es_n: int = int(c.value_of(id, "stacks", CIRCUIT_EXTRA_STACK))
				for st in stacks.keys():
					stacks[st] = int(stacks[st]) + es_n
				acc["lines"].append("🔁 %s 状态反应 +%d 层" % [String(def.get("name", "回路")), es_n])
			"pierce_damage":
				var ab_p: float = c.value_of(id, "pierce", CIRCUIT_PIERCE_DAMAGE)
				acc["pierce"] = float(acc.get("pierce", 0.0)) + ab_p
				acc["lines"].append("🔁 %s 余波 +%d 穿透" % [String(def.get("name", "回路")), int(ab_p)])
			"pair_bonus":
				var pr_r: float = c.value_of(id, "ratio", CIRCUIT_PAIR_RATIO)
				var pair_add: float = float(acc.get("dmg", 0.0)) * pr_r
				acc["dmg"] = float(acc.get("dmg", 0.0)) + pair_add
				acc["lines"].append("🔁 %s 对子 +%d%% 效能" % [String(def.get("name", "回路")), int(round(pr_r * 100.0))])
			"tri_color_pierce":
				var tc_r: float = c.value_of(id, "ratio", CIRCUIT_TRI_COLOR_RATIO)
				var tri_add: float = float(acc.get("dmg", 0.0)) * tc_r
				acc["pierce"] = float(acc.get("pierce", 0.0)) + tri_add
				acc["lines"].append("🔁 %s 异色 +%d%% 穿透" % [String(def.get("name", "回路")), int(round(tc_r * 100.0))])
			"damage_shield_pierce":
				var ds_r: float = c.value_of(id, "ratio", CIRCUIT_DAMAGE_SHIELD_RATIO)
				var ds_add: float = float(acc.get("shield", 0.0)) * ds_r
				acc["pierce"] = float(acc.get("pierce", 0.0)) + ds_add
				acc["lines"].append("🔁 %s 攻守 +%d%% 护盾穿透" % [String(def.get("name", "回路")), int(round(ds_r * 100.0))])
			"cross_elem":
				var ce_sh: float = c.value_of(id, "shield")
				var ce_p: float = c.value_of(id, "pierce")
				acc["shield"] = float(acc.get("shield", 0.0)) + ce_sh
				_ctrl.player_shield = int(_ctrl.player_shield) + int(ce_sh)
				apply_enemy_damage(ce_p, true)
				acc["lines"].append("🔁 跨界回响 +%d 护盾、+%d 穿透追击" % [int(ce_sh), int(ce_p)])
			"status_burst":
				var sb_p: float = c.value_of(id, "pierce")
				apply_enemy_damage(sb_p, true)
				acc["lines"].append("🔁 异况迸发 +%d 穿透跳伤（不消层）" % int(sb_p))
			"full_block":
				var fb_d: float = c.value_of(id, "damage")
				apply_enemy_damage(fb_d, true)
				acc["lines"].append("🔁 铁壁反震反弹 %d 伤害" % int(fb_d))
	c.end_resolve()
	if _ctrl.hud != null:
		_ctrl.hud._log("🔁 回路触发：%s（%s）" % [str(ids), event])


const CIRCUIT_BONUS_DAMAGE := 5.0
const CIRCUIT_EXTRA_STACK := 1
const CIRCUIT_PIERCE_DAMAGE := 4.0
const CIRCUIT_PAIR_RATIO := 0.35        # 对子赔付：对子部分 +35% 效能（方案 §12.2）
const CIRCUIT_TRI_COLOR_RATIO := 0.20   # 异色协奏：本次伤害 +20% 穿透
const CIRCUIT_DAMAGE_SHIELD_RATIO := 0.30  # 攻守转换：护盾入账 +30% 穿透


# 常驻面板的数据：武器牌谱最多 2 条（避免面板过长），技能术式只显示与当前技能匹配的那条。
func _build_tray_entries(all_cards: Array, weapon_cards: Array, unlocked_weapon: Array, acc: Dictionary) -> Array:
	var out: Array = []
	var shown := 0
	for p in unlocked_weapon:
		if String(p.track) != "weapon_attack":
			continue
		if shown >= 2:
			break
		out.append(_tray_entry(p, weapon_cards, acc, "武器牌谱"))
		shown += 1
	var skill_load: Array = _ctrl.selected_skills.duplicate()
	if not skill_load.is_empty():
		var unlocked_skill: Array = _ctrl._pattern_system.unlocked_patterns(skill_load, _ctrl._pattern_tag_of)
		for p in unlocked_skill:
			if String(p.track) != "skill_support":
				continue
			var entry := _tray_entry(p, all_cards, acc, "技能术式")
			# 技能牌不在手牌时也显示，但组件会标成「未满足」，玩家能看出「差一张技能牌」
			out.append(entry)
			break
	return out


func _tray_entry(p, cards: Array, acc: Dictionary, section: String) -> Dictionary:
	var d: Dictionary = PATTERN_MATCHER.diagnose(cards, p.match_rule)
	var conds: Array = (p.match_rule as Dictionary).get("all", [])
	var parts: Array = []
	for i in range(conds.size()):
		parts.append({
			"text": PATTERN_MATCHER.describe_condition(conds[i]),
			"ok": (d["satisfied"] as Array).has(i),
		})
	var pid := String(p.id)
	var active := String(acc.get("pattern_weapon", "")) == pid or String(acc.get("pattern_skill", "")) == pid
	return {
		"section": section, "id": pid, "name": String(p.name), "icon": String(p.icon),
		"parts": parts, "done": bool(d["done"]), "active": active,
	}


func _pick_track(patterns: Array, track: String) -> Array:
	var out: Array = []
	for p in patterns:
		if String(p.track) == track:
			out.append(p)
	return out


# Sprint 2C 口径 A：SPIN 结算点按真实落定序列覆盖守护。只写状态，不改任何数值。
# 本轮落定了盾：取最后一个盾的元素（元素盾覆盖、白盾 element=="none" 洗回 "none"）；
# 本轮未落定任何盾（含失谐/P3 失败不调本函数或空落定）：player_shield > 0 保留旧 ward_element，<=0 置 "none"。
# _phase_defense 刚结算完调用本函数，末尾的 player_shield <= 0 保底同时覆盖强腐蚀等致 0 盾情形。
func _update_ward_element() -> void:
	var prev := String(_ctrl.ward_element)
	var landed_w: String = _ctrl.reel_system.last_landed_shield_element()
	if landed_w != "":
		_ctrl.ward_element = landed_w
	elif int(_ctrl.player_shield) <= 0:
		_ctrl.ward_element = "none"
	if int(_ctrl.player_shield) <= 0:
		_ctrl.ward_element = "none"
	if String(_ctrl.ward_element) != prev:
		_ctrl.invalidate_state()   # HUD 护盾染色跟随刷新


# —— 阶段 2：防御 / 增益 / 状态先落地 ——
func _phase_defense(acc: Dictionary) -> void:
	# Phase C：铁壁(shield)/回春(regen) 按回合生效，并入本回合护盾与治疗（F-0 聚合层）
	acc["shield"] += int(agg_shield())
	acc["heal"] += int(agg_regen())
	# 护符分量（守备/回春涓流）：聚合值里已包含，这里单独记出来供播报时「护符闪 → 它的数」
	acc["charm_shield"] = int(_ctrl.charm_shield_trickle) if _ctrl.deprived_level < 1 else 0
	acc["charm_heal"] = int(_ctrl.charm_heal_trickle) if _ctrl.deprived_level < 1 else 0
	# 2026-11-12 Step 1：腐蚀 / 禁疗在「全部来源聚合之后、落地之前」统一折算，
	# 覆盖符号、铁壁/回春等所有护盾/治疗来源，避免只砍符号的漏算。
	if _ctrl.debuffs != null:
		var shield_mult: float = _ctrl.debuffs.shield_mult()
		if shield_mult != 1.0 and acc["shield"] > 0:
			acc["shield"] = int(round(float(acc["shield"]) * shield_mult))
			_ctrl.hud._log("🧪 腐蚀：本回合护盾收益 ×%s" % ElementCounter.fmt_mult(shield_mult))
		var heal_mult: float = _ctrl.debuffs.heal_mult()
		if heal_mult != 1.0 and acc["heal"] > 0:
			acc["heal"] = int(round(float(acc["heal"]) * heal_mult))
			_ctrl.hud._log("🚫 禁疗：本回合治疗收益 ×%s" % ElementCounter.fmt_mult(heal_mult))
	if acc.get("element_resonance", false):
		for st in acc["status_stacks"].keys():
			acc["status_stacks"][st] += 1
	for st in acc["status_stacks"].keys():
		_ctrl.add_enemy_status(st, int(acc["status_stacks"][st]))
	if not _charm_pulsed_this_turn and _ctrl.deprived_level < 1:
		var defense_charms: Array = _ctrl.charm_paths_for_signal("defense")
		if not defense_charms.is_empty():
			_charm_pulsed_this_turn = true
			_pending_defense_charms = defense_charms
	# Sprint 1B 狂战钉行为代价：护符与转轮符号护盾入账归零（消耗品应急护盾不经过此通道）
	if acc["shield"] > 0 and _ctrl.charm_effects != null and _ctrl.charm_effects.blocks_passive_shield():
		_ctrl.hud._log("✦ 狂战钉：本回合护符/符号护盾被封印（%d → 0）" % int(acc["shield"]))
		acc["shield"] = 0
	if acc["shield"] > 0:
		_ctrl.player_shield += acc["shield"]
		acc["shield_gain"] = int(acc["shield"])
		_ctrl.hud._log("获得 %d 护盾" % acc["shield"])
	if acc["heal"] > 0:
		var missing: int = _ctrl.player_hp_max - _ctrl.player_hp
		var hp_gain: int = mini(int(acc["heal"]), missing)
		# 2026-11-23：治疗显示锁——先锁住旧血值，HP 数据照常落地，
		# 但血条保持旧值，直到 heal 格演出帧释放（与治愈音同帧）。音画/数据同步。
		if hp_gain > 0:
			_ctrl.hud.hold_heal_display(int(_ctrl.player_hp))
		_ctrl.player_hp += hp_gain
		acc["heal_gain"] = hp_gain
		var overflow_shield := 0
		if hp_gain > 0:
			_ctrl.hud._log("回复 %d HP" % hp_gain)
		# 2026-08-07 方案 A：治疗三连溢出转护盾（满血不浪费，三连独有奖励）
		# 三拍板②（2026-08-24）：单次溢出转盾 ≤ maxHP × heal_overflow_shield_cap_pct（20%）——
		# 防单次爆炸性囤盾；全面衰减机制挂 F6 盾流实测后再议
		if acc.get("heal_triple", false) and int(acc["heal"]) > missing:
			var shield_gain: int = int(acc["heal"]) - missing
			var overflow_cap: int = int(_ctrl.player_hp_max * DuelController.BALANCE.heal_overflow_shield_cap_pct)
			shield_gain = mini(shield_gain, overflow_cap)
			_ctrl.player_shield += shield_gain
			overflow_shield = shield_gain
			acc["heal_overflow_shield"] = shield_gain
			_ctrl.hud._log("治疗三连溢出转护盾 +%d（上限 %d）" % [shield_gain, overflow_cap])
		if int(acc["heal"]) - missing > 0 and _ctrl.charm_effects != null:
			_ctrl.charm_effects.on_heal_overflow(int(acc["heal"]) - missing)   # Sprint 1A：溢愈圣光
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_heal(hp_gain, overflow_shield)   # Step 1 复测：治疗/转盾只统计，不改结算
	if not acc["status_stacks"].is_empty():
		_ctrl.hud._log("敌人获得状态: " + _ctrl.status_system.status_summary(acc["status_stacks"]))
	# 状态飘字、血条刷新与收尾等待全部移到 _present_turn（敌方侧结算统一在攻击齐亮之后播报）


# —— 阶段 3：反制（三连钩子 / 破甲 / 核爆）——
func _phase_counter(counts: Dictionary, acc: Dictionary) -> void:
	# S10 T5 钩子点 + 破甲/核爆（2026-08-07 通用化：任意同符号三连触发；破甲仅限带破甲机制的武器/技能）。
	# current_gimmick 仅在 BOSS 房由 T2 的 BossGimmick 子类赋值；非 BOSS 房为 null，显式判空跳过（避免 ?. 在某些 4.x 不兼容）。
	if acc.get("triple", false):
		_ctrl.hud._log("⚡ 三连触发")
		if _ctrl.charm_effects != null:
			_ctrl.charm_effects.notify_triple()   # Sprint 1A：霜核三连挂霜并在攻击段前开启本回合增伤
		if _ctrl.current_gimmick != null:
			_ctrl.current_gimmick.on_special_triple(_ctrl)   # BOSS 自定义钩子（三连感知，语义泛化）

	# 破甲：带破甲机制（triple_pierce）的连携 → 清甲；克制三连 → 核爆（清甲 + 按比例穿透）
	# G6-05 破城铸式把该武器的破甲所需连数降到 2（其它来源仍为 3）。
	var triple_pierce: bool = false
	var pierce_need := 3
	for key in counts:
		var sp: String = counts[key][0].resource_path
		for src in counts[key][3]:
			var source_id := String(src)
			var sk: String = ReelSystem.source_key(sp, source_id)
			var need := int(_ctrl._item_pierce_at.get(sk, 3) if source_id != "" else _ctrl._item_pierce_at.get(sp, 3))
			var has_pierce: bool = bool(_ctrl._item_pierce_map.get(sk, false) if source_id != "" else _ctrl._item_pierce_map.get(sp, false))
			var source_count := int(counts[key][3][src])
			var heavy_triple: bool = source_count >= 3 and int(_ctrl._source_archetype_map.get(source_id, -1)) == WeaponData.Archetype.HEAVY
			if (has_pierce and source_count >= need) or heavy_triple:
				triple_pierce = true
				pierce_need = mini(pierce_need, need)
				break
		if triple_pierce:
			break
	if acc.get("counter_triple", false):
		on_counter("element", 3, acc)
	elif triple_pierce:
		on_counter("special", pierce_need, acc)


# —— 阶段 5：已迁移武器的状态触发（T3-1）——
# 设计：武器状态从「轮上符号按格数结算」改为「实际攻击造成伤害后按概率触发，每把武器每次 SPIN 至多一次」。
# 只处理 status_migrated=true 的武器；其余武器走不到 randf()，行为与改前逐行一致。
# acc["source_dmg"] 的键 = 武器 id（source_id 非空）/"skill:<技能名>"（技能）/符号路径（无来源兜底）；
# 后两者查不到 WeaponData，直接跳过。
func _phase_migrated_status(acc: Dictionary) -> void:
	if _ctrl == null:
		return
	var dmg: Dictionary = acc.get("source_dmg", {})
	for k in dmg.keys():
		var wid := String(k)
		if float(dmg.get(wid, 0.0)) <= 0.0:
			continue
		if _migrated_status_done.has(wid):
			continue
		var wd: WeaponData = _ctrl.weapon_data_by_id(wid)
		if wd == null or not wd.status_migrated or String(wd.status_family) == "":
			continue
		_migrated_status_done[wid] = true
		if randf() < float(wd.status_chance):
			_ctrl.add_enemy_status(String(wd.status_family), int(wd.status_stacks))


# —— T3-H H-Step 3：技能命中赋状态 ——
# 只认技能实际造成的攻击伤害（acc["source_dmg"] 的 "skill:<id>" 键，>0 才算命中）；
# 空转/MISS/废铁/金币/护盾/治疗/增益不会产生该键。每技能每 SPIN 至多一次，
# 重复落线只重复伤害、不重复叠层；不使用概率判定，不调用 randf。
func _phase_skill_status(acc: Dictionary) -> void:
	if _ctrl == null:
		return
	var dmg: Dictionary = acc.get("source_dmg", {})
	if dmg.is_empty():
		return
	var by_id := {}
	for p in _ctrl.selected_skills:
		var sd: SkillData = load(String(p))
		if sd != null:
			by_id[String(sd.resource_path).get_file().get_basename()] = sd
	for k in dmg.keys():
		var src := String(k)
		if not src.begins_with("skill:") or float(dmg.get(src, 0.0)) <= 0.0:
			continue
		var sid := src.substr(6)
		if _skill_status_done.has(sid):
			continue
		var sd: SkillData = by_id.get(sid)
		if sd == null or String(sd.on_hit_status) == "" or int(sd.on_hit_status_stacks) <= 0:
			continue
		_skill_status_done[sid] = true
		var stacks := int(sd.on_hit_status_stacks)
		_ctrl.add_enemy_status(String(sd.on_hit_status), stacks)
		if _ctrl.hud != null:
			_ctrl.hud._log("✨ %s命中：施加 %s" % [
				String(sd.buff_name),
				_ctrl.status_system.status_summary({String(sd.on_hit_status): stacks})])


# —— Sprint 3B：技能战术杠杆（只认本 SPIN 落线的该技能来源，每技能每 SPIN 至多一次；零全局 RNG）——
func _landed_skill_ids(counts: Dictionary) -> Dictionary:
	var out := {}
	for key in counts:
		var d: Array = counts[key]
		if String(d[0].kind) == "trash":
			continue
		for src_k in (d[3] as Dictionary).keys():
			var sk := String(src_k)
			if sk.begins_with("skill:"):
				out[sk.substr(6)] = true
	return out


func _current_dot_tick_damage() -> float:
	if _ctrl == null or _ctrl.status_system == null:
		return 0.0
	var sb := float(_ctrl.charm_status_boost) if int(_ctrl.deprived_level) < 1 else 1.0
	var total := 0.0
	for st in _ctrl.enemy_status.keys():
		var key := String(st)
		var stacks := maxi(0, int(_ctrl.enemy_status[key]))
		var base := float(_ctrl.status_system.status_base(key))
		if stacks > 0 and base > 0.0:
			var em := ElementCounter.multiplier(_ctrl.status_system.status_element(key), String(_ctrl.enemy_element))
			total += float(stacks) * base * em * sb
	return total


func _phase_skill_levers(counts: Dictionary, acc: Dictionary) -> void:
	if _ctrl == null:
		return
	var landed := _landed_skill_ids(counts)
	if landed.is_empty():
		return
	var done := {}
	for p in _ctrl.selected_skills:
		var path := String(p)
		if path == "":
			continue
		var sid := path.get_file().get_basename()
		if not landed.has(sid) or done.has(sid):
			continue
		var sd: SkillData = load(path)
		if sd == null or String(sd.lever_id) == "" or bool(sd.archived):
			continue
		done[sid] = true
		var lp: Dictionary = sd.lever_params
		match String(sd.lever_id):
			"weapon_amp":
				# 邻列增幅：把同次 SPIN 非技能（武器/资源）来源伤害按 ratio 追加进本轮总伤，放大主武器而非稀释
				var wdmg := 0.0
				for k in acc.get("source_dmg", {}).keys():
					if not String(k).begins_with("skill:"):
						wdmg += float(acc["source_dmg"][k])
				var bonus := int(round(wdmg * float(lp.get("ratio", 0.0))))
				if bonus > 0:
					acc["dmg"] = float(acc.get("dmg", 0.0)) + float(bonus)
					acc["lines"].append("⚔ %s【邻列增幅】：武器伤害追加 +%d" % [sd.buff_name, bonus])
			"adjacent_pierce":
				# 邻列共鸣追击：按本 SPIN 落线的武器来源数追加穿透打击
				var w_srcs := {}
				for key2 in counts:
					var d2: Array = counts[key2]
					if String(d2[0].kind) == "trash":
						continue
					for sk2 in (d2[3] as Dictionary).keys():
						var src_s := String(sk2)
						if src_s != "" and not src_s.begins_with("skill:"):
							w_srcs[src_s] = true
				var pierce_dmg := float(int(lp.get("per_weapon_col", 0))) * float(w_srcs.size())
				if pierce_dmg > 0.0:
					apply_enemy_damage(pierce_dmg, true)
					acc["lines"].append("⚔ %s【邻列共鸣】：%d 源穿透追击 %.0f" % [sd.buff_name, w_srcs.size(), pierce_dmg])
			"trash_convert":
				# 废铁转化：同次 SPIN 废铁/空转格转护盾（可附治疗），不碰全局 RNG
				var tn := _charm_trash_count()
				if tn <= 0:
					for key3 in counts:
						if String((counts[key3] as Array)[0].kind) == "trash":
							tn += int((counts[key3] as Array)[2])
				if tn > 0:
					var sh_add := int(lp.get("shield", 0)) * tn
					var heal_add := int(lp.get("heal", 0)) * tn
					var sh_gain := 0
					if sh_add > 0 and not (_ctrl.charm_effects != null and _ctrl.charm_effects.blocks_passive_shield()):
						_ctrl.player_shield = int(_ctrl.player_shield) + sh_add
						sh_gain = sh_add
					var hp_gain := 0
					if heal_add > 0:
						var before_hp := int(_ctrl.player_hp)
						_ctrl.player_hp = mini(int(_ctrl.player_hp_max), before_hp + heal_add)
						hp_gain = int(_ctrl.player_hp) - before_hp
						var overflow: int = maxi(0, before_hp + heal_add - int(_ctrl.player_hp_max))
						if overflow > 0 and _ctrl.charm_effects != null:
							_ctrl.charm_effects.on_heal_overflow(overflow)
					acc["lines"].append("🛡 %s【废铁转化】：%d 废铁 → +%d 护盾、+%d 生命" % [sd.buff_name, tn, sh_gain, hp_gain])
			"dot_detonate":
				# 异常引爆：按当前可结算 DoT 一次比例穿透爆发，不消耗任何状态层数
				var dot_base := _current_dot_tick_damage()
				var burst := int(round(dot_base * float(lp.get("ratio", 0.0))))
				if burst > 0:
					apply_enemy_damage(float(burst), true)
					acc["lines"].append("💥 %s【异常引爆】：DoT 额外爆发 %d（不消层）" % [sd.buff_name, burst])
			"heavy_suppress":
				# 重击压制：削减敌方本拍攻击（heavy 意图额外削减），直接作用于当前意图表
				var ei: Dictionary = _ctrl.enemy_intent
				var itype := String(ei.get("type", ""))
				if ei.has("value") and itype in ["attack", "heavy", "double", "rule"]:
					var cut := int(lp.get("cut", 0)) + (int(lp.get("heavy_cut", 0)) if itype == "heavy" else 0)
					ei["value"] = maxi(0, int(ei["value"]) - cut)
					acc["lines"].append("🛡 %s【重击压制】：敌方本拍攻击 -%d（剩余 %d）" % [sd.buff_name, cut, int(ei["value"])])


# —— 阶段 4：攻击结算与回合收口 ——
func _phase_attack(counts: Dictionary, acc: Dictionary) -> void:
	# —— 攻击结算（先破甲后掉血；穿透符号直接扣 HP）——
	# Phase C：迅捷(damage_mult) 对本回合总伤害做乘算（F-0 聚合层，含护符乘区）
	var buff_mult = agg_damage_mult()
	# 攻击侧同理：只有「提供伤害类效果」的护符才闪。
	if not _charm_pulsed_this_turn and _ctrl.deprived_level < 1:
		var damage_charms: Array = _ctrl.charm_paths_for_signal("damage")
		if not damage_charms.is_empty():
			_charm_pulsed_this_turn = true
			_pending_damage_charms = damage_charms
	# 2026-11-12 Step 1：虚弱对「连线+穿透」总伤害乘算；核爆按 maxHP 比例，不受虚弱影响。
	var debuff_mult: float = _ctrl.debuffs.damage_mult() if _ctrl.debuffs != null else 1.0
	# 迷面诡匠「镜面夺盾」的无盾兜底：下回合伤害打折，用掉即清（一次性）
	var mirror_mult: float = float(_ctrl.mirror_dmg_mult)
	_ctrl.mirror_dmg_mult = 1.0
	var assault = _ctrl.assault_next_spin
	# G03 元素共鸣：本回合连线伤害 ×1.15（普通与穿透同属连线来源），五元素均生效。
	var res_mult: float = 1.15 if bool(acc.get("element_resonance", false)) else 1.0
	acc["resonance_mult"] = res_mult
	var mw_mult: float = 1.0 + float(acc.get("multi_weapon_ratio", 0.0))
	var normal_subtotal = (acc["dmg"] + acc["special"]) * mw_mult
	var pierce_subtotal = acc.get("pierce", 0.0)
	var normal_total = int(normal_subtotal * assault * buff_mult * res_mult * DuelController.BALANCE.player_dmg_mult * debuff_mult * mirror_mult)
	var pierce_total = int(pierce_subtotal * assault * buff_mult * res_mult * DuelController.BALANCE.player_dmg_mult * debuff_mult * mirror_mult)
	_ctrl.assault_next_spin = 1
	var total = normal_total + pierce_total
	# S2：伤害分解只进调试日志（Debug.log），屏幕仅保留总伤害飘字（见下方 _popup）
	if not acc["lines"].is_empty():
		var blk := ["🔍 伤害分解"]
		blk.append_array(acc["lines"])
		var tail := []
		var cm = _ctrl.charm_damage_mult
		var bm = buff_damage_mult()
		if cm != 1.0:
			tail.append("护符×%s" % ElementCounter.fmt_mult(cm))
		if bm != 1.0:
			tail.append("增益×%s" % ElementCounter.fmt_mult(bm))
		if assault != 1:
			tail.append("强袭×%s" % ElementCounter.fmt_mult(float(assault)))
		if res_mult != 1.0:
			tail.append("共鸣×%s" % ElementCounter.fmt_mult(res_mult))
		if debuff_mult != 1.0:
			tail.append("虚弱×%s" % ElementCounter.fmt_mult(debuff_mult))
		if DuelController.BALANCE.player_dmg_mult != 1.0:
			tail.append("全局×%s" % ElementCounter.fmt_mult(DuelController.BALANCE.player_dmg_mult))
		if pierce_total > 0:
			tail.append("穿透直击")
		if tail.is_empty():
			blk.append("   合计 = %d" % total)
		else:
			blk.append("   小计 %d × %s = %d" % [int(round(normal_subtotal + pierce_subtotal)), " × ".join(tail), total])
		Debug.log("\n".join(blk))
	# 先破甲后掉血：非穿透先扣护甲溢出进 HP；穿透直接扣 HP
	if normal_total > 0:
		apply_enemy_damage(normal_total, false)
	if pierce_total > 0:
		apply_enemy_damage(pierce_total, true)
	if total > 0:
		if _ctrl.current_gimmick != null:
			_ctrl.current_gimmick.on_damaged(_ctrl, total)
		var elem_tag := ""
		if _ctrl._eval_adv:
			elem_tag += " [克制]"
		if _ctrl._eval_dis:
			elem_tag += " [抵抗]"
		if buff_mult != 1.0:
			elem_tag += "⚡"
		# 只记账，飘字与攻击动画留到 _present_turn 的「攻击齐亮」步骤
		acc["total_damage"] = total
		acc["elem_tag"] = elem_tag
		_ctrl.hud._log("连线造成 %d 伤害%s（护甲剩 %d）" % [total, elem_tag, int(_ctrl.enemy_armor)])
	# Step 5：底部单行短反馈（连击/克制/总伤害）。纯展示：读本回合结算结果，不改数值、不加时序等待。
	# G7-D Step 5：护盾/治疗只报真实入账值（满血无回血时不显示「恢复」）。
	_phase_turn_close(acc)


# —— W4（2026-12-06）：回合收口（从 _phase_attack 末尾提取）——
# 失谐分支必须照样执行这些步骤（W0 §4「仍执行 tick_buffs/tick_turn_end/on_turn_resolved/apply_enemy_hp_floor」），
# 因此单独成函数；正常路径在 _phase_attack 末尾调用，执行顺序与提取前逐行一致。
func _phase_turn_close(acc: Dictionary) -> void:
	_ctrl.apply_enemy_hp_floor()   # P-审计 P1：爆发/穿透等一切扣血后统一收口（血锁防旁路）
	# 底部短反馈 / 血条刷新 / 前摇动画全部移到 _present_turn，按「读格 → 攻击齐亮」的顺序播报
	# 天平审判官：玩家转轮结算完成通知（空转/MISS 回合也触发，规则判定读 ctrl.grid 停轮结果）
	if _ctrl.current_gimmick != null:
		_ctrl.current_gimmick.on_turn_resolved(_ctrl)
	# Phase C：回合末递减增益剩余回合
	tick_buffs()
	# 2026-11-12 Step 1：减益计时在「玩家实际经历完本回合」后结算（施放当回合不扣）。
	if _ctrl.debuffs != null:
		_ctrl.debuffs.tick_turn_end(_ctrl)
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_turn(bool(acc.get("triple", false)))   # M1-06：回合与三连率
	_ctrl.invalidate_state()   # 伤害/护盾/状态与 gimmick 钩子写入（on_special_triple/on_damaged/on_turn_resolved）统一在此覆盖


# —— W4（2026-12-06）：同调失谐分支 ——
# 无效域（W0 §4）：普通/技能攻击（含穿透/暴击/元素）、护盾、治疗、增益、金币、命中赋状态、
# 元素爆发、克制核爆、G/W/T/U、签名、回路、牌谱、护符触发、元素精华——一律不结算。
# 保留：既有 DoT 层与既有 DoT 伤害、既有护盾、房间级状态、上回合已获增益的剩余回合。
# 强袭（assault_next_spin）作废且不退次数：这里照常把倍率归 1（与 _phase_attack 的消费点一致）。
func _detune_turn(acc: Dictionary) -> void:
	if float(_ctrl.assault_next_spin) != 1.0:
		_ctrl.hud._log("🎼 已失谐：强袭作废（次数不退）")
	_ctrl.assault_next_spin = 1.0
	_ctrl._elem_triple = false
	acc["detuned"] = true
	if _ctrl.hud != null:
		_ctrl.hud._log("🎼 本轮已失谐：本次 SPIN 的全部收益无效")
	_phase_turn_close(acc)


# —— W11b F4（2026-12-08）：P3 终局失败无效域（§9.5.7 / F0 0-D）——
# 与 `_detune_turn` 同构：跳过全部收益阶段（攻击/治疗/护盾/增益/金币/命中赋状态/G/W/T/U/
# 签名/回路/核爆），但回合收口一致执行：既有 DoT 计时、既有护盾、房间级状态、
# 独立护符计时、gimmick.on_turn_resolved 与血锁都保留。
# 强袭同样作废且不退次数（本次 SPIN 已消费）；不追加处决重击（敌人按已预告意图正常行动）。
func _p3_fail_turn(acc: Dictionary) -> void:
	if float(_ctrl.assault_next_spin) != 1.0:
		_ctrl.hud._log("🎼 和解失败：强袭作废（次数不退）")
	_ctrl.assault_next_spin = 1.0
	_ctrl._elem_triple = false
	acc["p3_failed"] = true
	if _ctrl.hud != null:
		_ctrl.hud._log("🌕 和解失败：本次 SPIN 收益全部无效——攻击/治疗/护盾/增益/金币/命中状态/组合/回路/核爆；既有 DoT、护盾与护符保留")
	_phase_turn_close(acc)


# ---------------------------------------------------------------------------
# 回合播报（2026-11-16）：结算与表现分离——先全部算完，再按「读格 → 攻击齐亮」回放。
# 纯展示：只读 acc / grid，不写战斗状态、不改数值、不消耗 RNG。
# 分组依据是「接收方」而不是「效果类型」：
#   玩家侧收益（治疗/护盾/金币/增益）→ 按格子左到右逐个亮起并出数
#   敌人侧结算（攻击/状态）          → 所有攻击格一起亮，只出一次总伤害
# ---------------------------------------------------------------------------

func _cell_kind(reel: int) -> String:
	if reel < 0 or reel >= _ctrl.grid.size() or _ctrl.grid[reel].is_empty():
		return ""
	var sym = _ctrl.grid[reel][0]
	return String(sym.kind) if sym != null else ""


func _cell_source(reel: int) -> String:
	if reel < 0 or reel >= _ctrl.grid_src.size() or _ctrl.grid_src[reel].is_empty():
		return ""
	return String(_ctrl.grid_src[reel][0])


func _cell_is_gold(reel: int) -> bool:
	if reel < 0 or reel >= _ctrl.grid.size() or _ctrl.grid[reel].is_empty():
		return false
	return _ctrl.grid[reel][0] == DuelController.GOLD_SYMBOL


# 玩家侧收益格：按格读出数；其余（攻击/状态/MISS）归入「攻击齐亮」
func _cell_is_player_gain(reel: int) -> bool:
	if _cell_is_gold(reel):
		return true
	var k := _cell_kind(reel)
	# 2026-11-23：status（施加状态层）属增益，应与 heal/shield/buff 一起逐格闪烁，
	# 不能归入 attack_reels 走「攻击齐亮」——否则会和攻击符号同时闪且播错音。
	return k == "heal" or k == "shield" or k == "buff" or k == "status"


func _reels_of_source(src: String) -> Array:
	var out: Array = []
	for reel in DuelController.REELS:
		if _cell_source(reel) == src:
			out.append(reel)
	return out


# 把某来源的总量均分到它的各格，余数给最后一格 → 各格之和必然等于总量（不会出现对不上）
func _alloc_by_reels(total: float, reels: Array) -> Dictionary:
	var out := {}
	var n: int = reels.size()
	if n <= 0:
		return out
	var rounded: int = int(round(total))
	var per: int = int(floor(float(rounded) / float(n)))
	for i in n:
		out[int(reels[i])] = per if i < n - 1 else rounded - per * (n - 1)
	return out


# 该格的收益文本（治疗/护盾/金币）；无收益返回空字典
func _gain_text_of_reel(reel: int, acc: Dictionary) -> Dictionary:
	if _cell_is_gold(reel):
		return {"text": "💰+%d" % int(DuelController.BALANCE.gold_per_coin), "color": Palette.POP_GOLD}
	var src := _cell_source(reel)
	var k := _cell_kind(reel)
	var reels := _reels_of_source(src)
	if k == "heal":
		# 治疗有满血上限：按「真实入账 / 总治疗」缩放，保证各格数字之和 == 血条实际回血量
		var scale := 0.0
		if float(acc["heal"]) > 0.0:
			scale = float(int(acc.get("heal_gain", 0))) / float(acc["heal"])
		var v: int = int(_alloc_by_reels(float(acc["source_heal"].get(src, 0.0)) * scale, reels).get(reel, 0))
		if v > 0:
			return {"text": "❤+%d" % v, "color": Palette.POP_HEAL}
	elif k == "shield":
		var v2: int = int(_alloc_by_reels(float(acc["source_shield"].get(src, 0.0)), reels).get(reel, 0))
		if v2 > 0:
			return {"text": "🛡+%d" % v2, "color": Palette.POP_SHIELD}
	return {}


# N-04：演出等待统一走这里——快速跳过只把「等待时长」压到 0，不改任何结算/数值/RNG。
# 跳过标志由 duel_controller.presentation_skip 提供（按键触发，演出中按一次即生效到本回合结束）。
# T3-M0：只读累计必须先于跳过判断，保证 planned 与 skip 开关无关；is_shield 仅用于记账分流。
func _present_wait(tree: SceneTree, seconds: float, is_shield: bool = false) -> void:
	if seconds <= 0.0:
		return
	if presentation_timing_enabled:
		presentation_planned_turn += seconds
		presentation_planned_room += seconds
		presentation_planned_run += seconds
		if is_shield:
			presentation_shield_turn += seconds
			presentation_shield_room += seconds
			presentation_shield_run += seconds
	if _ctrl.presentation_skip:
		# 压到最小一帧，保证 await 链仍推进（不原地卡死），但不产生可感知等待。
		if presentation_timing_enabled:
			presentation_skipped_seconds += seconds
		await tree.process_frame
		return
	if presentation_timing_enabled:
		presentation_actual_waited += seconds
	await tree.create_timer(seconds, false).timeout

# N-04：牌谱追加贡献的只读展示文案。数据来自结算时 pattern_effects 写入 acc["lines"] 的行，
# 这里只是筛选/拼接，不重算数值、不改 acc。无牌谱贡献行时返回空串（该步跳过、零额外等待）。
func _pattern_contrib_text(acc: Dictionary) -> String:
	var lines: Array = acc.get("lines", [])
	var parts: Array[String] = []
	for l in lines:
		var s := String(l).strip_edges()
		# pattern_effects 的贡献行统一带「✦」或「牌谱」前缀；伤害分解行是「🔍 伤害分解」不算。
		if s.begins_with("✦") or s.contains("牌谱「") or s.contains("共鸣") or s.contains("连携") \
				or s.contains("处刑") or s.contains("磨砺") or s.contains("术式") or s.contains("圣辉") \
				or s.contains("二重") or s.contains("爆发连携"):
			parts.append(s)
	if parts.is_empty():
		return ""
	return "✦ " + " / ".join(parts)

# N-04：牌谱横幅串行显示——按入队顺序逐条展示，每条之间留短间隔，避免单例横幅互相覆盖。
# 普通 SPIN（banners 为空）不进入此函数，零额外等待。
func _present_banners(tree: SceneTree, banners: Array) -> void:
	for i in banners.size():
		var b: Dictionary = banners[i]
		_ctrl.hud.show_pattern_banner_seq(String(b.get("text", "")), b.get("color", Palette.POP_DAMAGE), i)
		if i < banners.size() - 1:
			await _present_wait(tree, PATTERN_BANNER_HOLD)
		if _ctrl.in_loadout: return


# T3-M1：本回合全部护盾格（左 → 右顺序）。
func _shield_reels() -> Array:
	var out: Array = []
	for reel in DuelController.REELS:
		if _cell_is_player_gain(int(reel)) and _cell_kind(int(reel)) == "shield":
			out.append(int(reel))
	return out


# T3-M1：护盾格的逐格明细（值 / 符号名 / 来源），只读 acc。
# 与 _gain_text_of_reel 的护盾分支使用同一分配公式，保证合并后的逐格数值
# 与合并前逐格飘字完全一致；每格一条，供 Debug.log 追溯与契约测试。
func _shield_group_rows(reels: Array, acc: Dictionary) -> Array:
	var rows: Array = []
	for r in reels:
		var reel := int(r)
		var src := _cell_source(reel)
		var alloc: Dictionary = _alloc_by_reels(float(acc["source_shield"].get(src, 0.0)), _reels_of_source(src))
		var v: int = int(alloc.get(reel, 0))
		var sym = _ctrl.grid[reel][0] if reel >= 0 and reel < _ctrl.grid.size() and not _ctrl.grid[reel].is_empty() else null
		rows.append({
			"reel": reel,
			"value": v,
			"symbol": String(sym.name) if sym != null else "",
			"source": src,
		})
	return rows


# T3-M1：≥2 护盾格的合并表现——所有护盾格齐亮、一次汇总飘字、一次等待；
# 逐格来源与单格数值只写 Debug.log（不新增玩家侧明细 UI）。
func _present_shield_group(tree: SceneTree, reels: Array, acc: Dictionary) -> void:
	var rows: Array = _shield_group_rows(reels, acc)
	var total := 0
	for row in rows:
		total += int(row["value"])
		Debug.log("护盾 +%d｜%s｜来源 %s" % [
			int(row["value"]), String(row["symbol"]), String(row["source"])])
	shield_present_groups_turn += 1
	shield_present_cells_turn += rows.size()
	shield_present_last_text = "护盾 +%d" % total
	_ctrl.hud.sweep_light_cells_together(reels)
	_ctrl.reel_system.play_symbol_sfx("shield")
	if total > 0:
		_ctrl.hud._popup(shield_present_last_text, Palette.POP_SHIELD, _ctrl.hud._player_sprite_anchor())
		_ctrl.hud._refresh_meta()
	await _present_wait(tree, SHIELD_MERGE_HOLD, true)
	if _ctrl.in_loadout: return


func _present_turn(acc: Dictionary, counts: Dictionary) -> void:
	var tgen: int = _turn_gen_now()
	var tree: SceneTree = _ctrl.get_tree()
	presentation_begin_turn()

	# 2026-11-23：逐格间隔统一 0.42s（用户拍板——多符号回合也回到原始节奏，不再动态拉长）。
	const PRESENT_STEP := CELL_PRESENT_STEP

	# ⓪ 牌型横幅结算时已入队；按「合并表现」口径推迟到 ④，与挥砍、伤害数字同帧出现，
	# 让牌型身份读作「这一次攻击的名号」，而不是先弹横幅、再单独来一次攻击。
	var banners: Array = acc.get("pending_banners", [])

	# T3-M1：先找出全部护盾格；≥2 格时合并为一组表现（单盾格仍走原逐格路径）。
	var shield_reels: Array = _shield_reels()
	var merge_shields: bool = shield_merge_enabled and shield_reels.size() >= 2
	var shield_group_done := false

	# ① 护符（玩家侧）先闪 → 报它的分量（守备/回春涓流不由任何格子提供，必须早于读格）
	if not _pending_defense_charms.is_empty():
		_ctrl.hud.pulse_charm_card(_pending_defense_charms)
		await _present_wait(tree, CHARM_FLASH_HOLD)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
		var cs: int = int(acc.get("charm_shield", 0))
		var ch: int = int(acc.get("charm_heal", 0))
		if cs > 0:
			_ctrl.hud._popup("🛡+%d" % cs, Palette.POP_SHIELD, _ctrl.hud._player_sprite_anchor())
		if ch > 0:
			_ctrl.hud._popup("❤+%d" % ch, Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
		if cs > 0 or ch > 0:
			_ctrl.hud._refresh_meta()
			await _present_wait(tree, POPUP_BEAT)
			if _ctrl.in_loadout or _turn_gen_now() != tgen: return

	# ② 读格：左 → 右，逐个亮起并出数；攻击格跳过（留给 ④）
	var attack_reels: Array = []
	var trash_reels: Array = []   # MISS/废铁：收集起来，等其它格子都闪完后单独错时闪（见 ④b）
	for reel in DuelController.REELS:
		if not _cell_is_player_gain(reel):
			# 2026-11-23：MISS/废铁(trash)是负面结果，不与攻击/增益同时闪。
			# 此处只收集，不立即闪——真正的闪烁放在 ④b，错开时间避免视觉重叠。
			if _cell_kind(reel) == "trash":
				trash_reels.append(reel)
			else:
				attack_reels.append(reel)
			continue
		# T3-M1：合并组只在第一个护盾格处出现一次；后续护盾格不再逐格亮/弹/等。
		if merge_shields and _cell_kind(reel) == "shield":
			if shield_group_done:
				continue
			shield_group_done = true
			await _present_shield_group(tree, shield_reels, acc)
			if _ctrl.in_loadout or _turn_gen_now() != tgen: return
			continue
		_ctrl.hud.sweep_light_cell(reel)
		if _cell_is_gold(reel):
			_ctrl.reel_system.play_coin_sfx()   # 金币图标闪烁：RPG Audio handleCoins
		elif _cell_kind(reel) != "heal":
			# 2026-11-23：heal 格闪时不播音——治愈音只在血条真增长时播（见下方）。
			_ctrl.reel_system.play_symbol_sfx(_cell_kind(reel))
		var g := _gain_text_of_reel(reel, acc)
		if not g.is_empty():
			_ctrl.hud._popup(String(g["text"]), g["color"], _ctrl.hud._player_sprite_anchor())
			_ctrl.hud._refresh_meta()   # 血条在这一帧增长
		# 2026-11-23：heal 格演出时总是播治愈音——满血摇到治疗格也要有反馈，
		# 否则"像没发生作用"。血条释放仍只在真涨时(内部无锁会跳过)，音画各自正确。
		var is_heal: bool = _cell_kind(reel) == "heal"
		var is_shield: bool = _cell_kind(reel) == "shield"
		if is_heal:
			_ctrl.hud.release_heal_display()   # 血条真涨才有效，满血无锁直接跳过
			_ctrl.reel_system.play_heal_sfx()
		# 治愈音实测 1.50s（可听内容约至 1.45s），比逐格间隔长，播完再进下一格，避免与上一段治愈音重叠。
		var step: float = maxf(PRESENT_STEP, HEAL_SFX_HOLD) if is_heal else PRESENT_STEP
		await _present_wait(tree, step, is_shield)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return

	# ②b 无格子归属的玩家侧飘字（增益授予）——放在读格之后，避免抢在转轮前面
	for pp in acc["pending_player_pops"]:
		_ctrl.hud._popup(String(pp["text"]), pp["color"], _ctrl.hud._player_sprite_anchor())
	if not (acc["pending_player_pops"] as Array).is_empty():
		_ctrl.hud._refresh_meta()
		await _present_wait(tree, POPUP_BEAT)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return

	# ③ 护符（伤害侧）
	if not _pending_damage_charms.is_empty():
		_ctrl.hud.pulse_charm_card(_pending_damage_charms)
		await _present_wait(tree, CHARM_FLASH_HOLD)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return

	# ④ N-04 牌谱提示时序（只在牌谱实际触发时增加短停顿，普通 SPIN 零额外等待）：
	#    最后一列停稳（turn_flow 已 await spin_finished）
	#      → 牌谱名称短提示（横幅，逐条串行不覆盖）
	#      → 符号与牌谱追加贡献
	#      → 总伤害
	var total: int = int(acc.get("total_damage", 0))
	var has_banners: bool = not banners.is_empty()
	if not attack_reels.is_empty():
		_ctrl.hud.sweep_light_cells_together(attack_reels)
		# 齐亮音效只在真攻击（damage/special）时播一次，代表本批攻击（避免同帧叠音）。
		# status（燃烧/中毒）虽在 attack_reels 里一起亮，但不算真攻击，不发音。
		var has_real_attack: bool = false
		for rr in attack_reels:
			var kk := _cell_kind(int(rr))
			if kk == "damage" or kk == "special":
				has_real_attack = true
				break
		if has_real_attack:
			_ctrl.reel_system.play_symbol_sfx("damage")
		await _present_wait(tree, ATTACK_FLASH_HOLD)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
	# ④a MISS/废铁(trash)错时单独闪：等收益格逐格闪完、攻击格齐亮淡出后才闪，
	# 时间上与其它格子完全分离，避免看起来"跟攻击/增益一起亮"。无音效。
	if not trash_reels.is_empty():
		await _present_wait(tree, POPUP_BEAT)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
		for rr in trash_reels:
			_ctrl.hud.sweep_light_cell(int(rr))
	# —— 牌谱名称短提示（先看清牌型）——
	if has_banners:
		await _present_banners(tree, banners)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
		await _present_wait(tree, PATTERN_BANNER_HOLD)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
	# —— 符号与牌谱追加贡献（把「大数字从哪来」先讲清楚）——
	if has_banners:
		var contrib: String = _pattern_contrib_text(acc)
		if contrib != "":
			_ctrl.hud._popup(contrib, Palette.POP_BUFF, _ctrl.hud._enemy_sprite_anchor())
			await _present_wait(tree, PATTERN_CONTRIB_HOLD)
			if _ctrl.in_loadout or _turn_gen_now() != tgen: return
	# —— 总伤害（最后才看到大数字）——
	if total > 0:
		if _ctrl.hud.animator != null:
			# 仅玩家武器攻击播斩击粒子；敌人掉血闸口的 play_enemy_attack 不播（with_slash 默认 false）
			_ctrl.hud.animator.play_attack("player", "enemy", true)
		# N-03：命中帧一到才把敌人幽灵值切成真实值 + 弹分项飘字（护甲/HP/穿透）。
		_ctrl.hud.release_enemy_preview()
		# T4：命中帧后按账本顺序逐段回放（只读事件，不改结算值）。只 drain 一次，
		# 事件数 0 段（纯破甲/空转）补总伤害大数字；>=2 段已有逐段飘字；恰好 1 段回放已弹过，不叠第二条。
		var dmg_events: Array = _ctrl.damage_ledger.drain()
		await _ctrl.hud.play_damage_events(dmg_events, _ctrl.enemy_hp_max, _ctrl.presentation_skip)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
		if _should_show_total_popup(dmg_events.size()):
			_ctrl.hud._popup("-%d%s" % [total, String(acc.get("elem_tag", ""))], Palette.POP_DAMAGE, _ctrl.hud._enemy_sprite_anchor())
		_ctrl.hud._refresh_meta()
		await _present_wait(tree, PRESENT_STEP)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
	elif has_banners:
		# 纯增益/防御牌谱（本回合无攻击伤害）：横幅 + 贡献已播，留一个短收尾
		await _present_wait(tree, POPUP_BEAT)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
	# ④b 敌人侧后续飘字（元素爆发 / 克制核爆）——跟在总伤害之后
	for ep in acc["pending_enemy_pops"]:
		_ctrl.hud._popup(String(ep["text"]), ep["color"], _ctrl.hud._enemy_sprite_anchor())
	if not (acc["pending_enemy_pops"] as Array).is_empty():
		await _present_wait(tree, POPUP_BEAT)
		if _ctrl.in_loadout or _turn_gen_now() != tgen: return
	if not (acc["status_stacks"] as Dictionary).is_empty():
		_ctrl.hud._popup(_ctrl.status_system.status_summary(acc["status_stacks"]), Palette.POP_STATUS, _ctrl.hud._enemy_sprite_anchor())

	# N-03 兜底：若本回合有破甲但无伤害（total=0，上面 total>0 分支未释放），
	# 或纯增益/空转导致幽灵值残留，统一在此释放，保证任何路径都不跨帧残留幽灵值。
	_ctrl.hud.release_enemy_preview()
	# T4 兜底：破甲无伤害 / 空转路径也要把账本取空，避免残留到下个表现阶段。
	await _ctrl.hud.play_damage_events(_ctrl.damage_ledger.drain(), _ctrl.enemy_hp_max, _ctrl.presentation_skip)
	if _ctrl.in_loadout or _turn_gen_now() != tgen: return
	# 治疗锁兜底：本回合治疗若全来自 regen/护符（无 heal 符号格），锁不会在逐格演出中释放，
	# 在此统一释放，保证血条不跨回合残留旧值。
	_ctrl.hud.release_heal_display()
	# ⑤ 收尾：底部短反馈 → 留出阅读时间
	_ctrl.hud._show_turn_feedback(counts, total, bool(acc.get("triple", false)), _ctrl._elem_triple,
		int(acc.get("shield_gain", 0)), int(acc.get("heal_gain", 0)), int(acc.get("heal_overflow_shield", 0)),
		_turn_armor_cleared, _turn_counter_burst)
	await _present_wait(tree, TURN_TAIL_HOLD)
	if _ctrl.in_loadout or _turn_gen_now() != tgen: return



# ---------------------------------------------------------------------------
# 属性聚合层 (F-0) — 所有「修正轴」的统一查询入口
# ---------------------------------------------------------------------------
# 本层把「加法标量 / 乘法标量 / 符号权重」三类轴统一成一组 agg_* 查询，
# 调用方只认聚合层、不认具体来源。新增修正轴只需在对应 agg_* 末尾加一行求和。
# 注意：本层只聚合「每符号 / 每回合」类修正；房开局护盾等「房间级」修正仍在原位处理。
# P0：以下结算聚合已抽到 BattleMath（参数化纯函数），此处仅剩薄包装。
# ---------------------------------------------------------------------------

func agg_power_flat() -> float:
	var charm_pb: int = _ctrl.charm_power_bonus if _ctrl.deprived_level < 1 else 0   # 无名虚空：护符剥夺
	return BattleMath.agg_power_flat(_ctrl._reward_system.run_power_bonus, charm_pb, _ctrl.player_buffs)

func agg_shield() -> float:
	var charm_st: int = _ctrl.charm_shield_trickle if _ctrl.deprived_level < 1 else 0   # 无名虚空：护符剥夺
	return BattleMath.agg_shield(_ctrl.player_buffs, charm_st)

func agg_regen() -> float:
	var charm_ht: int = _ctrl.charm_heal_trickle if _ctrl.deprived_level < 1 else 0   # 无名虚空：护符剥夺
	return BattleMath.agg_regen(_ctrl.player_buffs, charm_ht)

func agg_damage_mult() -> float:
	var charm_dm: float = _ctrl.charm_damage_mult if _ctrl.deprived_level < 1 else 1.0   # 无名虚空：护符乘区剥离
	return BattleMath.agg_damage_mult(charm_dm, _ctrl.player_buffs)

# —— 符号权重轴（本局符号灌注；武器级权重见 _build_pool）——
func agg_symbol_weight_mod(sym: SymbolData) -> float:
	return BattleMath.agg_symbol_weight_mod(_ctrl._reward_system.run_symbol_bonus, sym)


# ---------------------------------------------------------------------------
# Phase C 主动增益：符号自描述（sym.buff_effect / buff_value / buff_turns），零查表
# player_buffs: SymbolData -> 剩余回合数
# ---------------------------------------------------------------------------
func grant_buff(sym: SymbolData, mult: int, acc: Dictionary = {}) -> void:
	var add = max(1, sym.buff_turns) * mult
	_ctrl.player_buffs[sym] = int(_ctrl.player_buffs.get(sym, 0)) + add
	# 入队，由 _present_turn 在读格之后统一发出（避免早于转轮读格）
	if not acc.is_empty():
		acc["pending_player_pops"].append({"text": "%s+%d" % [sym.label, add], "color": Palette.POP_BUFF})
	else:
		_ctrl.hud._popup("%s+%d" % [sym.label, add], Palette.POP_BUFF, _ctrl.hud._player_sprite_anchor())
	_ctrl.hud._log("技能：%s %s（剩余 %d 回合）" % [sym.label, sym.name, _ctrl.player_buffs[sym]])


# 乘法型增益（多个同时生效则连乘）
func buff_damage_mult() -> float:
	return BattleMath.buff_damage_mult(_ctrl.player_buffs)


# T30：按当前 frost 层数随机挑选冻结列（spin 前冰封，每轮重选，frost 持续期间不可瞄准）。
# 不封废铁：跳过当前显示为 trash 的列（冻结废铁格 = 浪费），全为废铁时回落随机。
# 2026-08-09 单侧性纪律：玩家侧冻结状态 = frozen StatusDef（frost 已回归纯敌人侧减攻）。
func pick_frozen_cols() -> Array[int]:
	var n: int = mini(_ctrl.player_frost, int(_ctrl.status_system.status_def("frozen").max_cols))
	if n <= 0:
		return []
	var candidates: Array[int] = []
	for r in DuelController.REELS:
		var sym: SymbolData = _ctrl.grid[r][0] if _ctrl.grid.size() > r and _ctrl.grid[r].size() > 0 else null
		if sym != null and sym.kind != "trash":   # 冻结不封废铁/MISS
			candidates.append(r)
	if candidates.size() < n:
		for r in DuelController.REELS:
			if not candidates.has(r):
				candidates.append(r)
	candidates.shuffle()
	var cols: Array[int] = []
	for i in n:
		cols.append(candidates[i])
	return cols


func tick_buffs() -> void:
	var expired: Array = []
	for sym in _ctrl.player_buffs.keys():
		_ctrl.player_buffs[sym] = int(_ctrl.player_buffs[sym]) - 1
		if _ctrl.player_buffs[sym] <= 0:
			expired.append(sym)
	for sym in expired:
		_ctrl.player_buffs.erase(sym)
		_ctrl.hud._log("增益结束：%s %s" % [sym.label, sym.name])


# P2：玩家侧 DoT 飘字按来源标签取元素色（与敌人侧 StatusDef.element 上色口径一致）。
# 反弹无对应元素，保留状态橙；未识别的 DoT 标签退回状态橙，避免误上成攻击红。
func _dot_pop_color(tag: String) -> Color:
	if tag.contains("灼烧") or tag.contains("🔥"):
		return ElementCounter.color("fire")
	if tag.contains("毒") or tag.contains("酸蚀") or tag.contains("悲伤") or tag.contains("☣"):
		return ElementCounter.color("poison")
	return Palette.POP_STATUS


# 敌人攻击玩家（debuff 减益由元素驱动：frost/poison = 敌人减攻）。本函数是对玩家伤害的唯一闸口。
# reason: attack = 敌人真实出手（播前冲+红闪+屏震）；dot / reflect = 持续伤害或反弹，
# 只走同一结算闸口（护盾/飘字/日志/反弹），不播攻击演出——否则玩家掉血就误读成「敌人又打了一次」。
# src_tag: 来源标签（如 "☣ 中毒" / "🔥 灼烧"），由调用方传入，用于 DoT/反弹飘字与日志的具体分类；留空则用 reason 默认文案。
# W1/C8（2026-12-06）：敌人攻击的「有效伤害」单一真源。
# 闸口 enemy_deal_damage 与 HUD 意图预告都调这里，保证「预告值 = 结算值」（W0 §7）。
# 包含：敌人减攻（霜/毒层）、机制强化倍率（boss_atk_mult）、玩家易伤、牌谱霜封、无封顶递增重击（P0-1 加法式增益）。
# 不含：玩家护盾吸收（盾是结算结果，不是预告值的一部分）。
# W5（2026-12-06）：软狂暴加在这里（W0 §7 要求 HUD 预告同步）。include_enrage=false 仅用于
# DoT/反弹等非直接攻击——狂暴是「基础 ATK」倍率，不应抬高毒伤/爆炸/反弹。
func enemy_attack_effective(raw: int, include_enrage: bool = true) -> int:
	var atk_down = 1.0 - min(0.5, _ctrl.enemy_status.get("frost", 0) * 0.2 + _ctrl.enemy_status.get("poison", 0) * 0.2)
	var taken_mult: float = _ctrl.debuffs.taken_mult() if _ctrl.debuffs != null else 1.0
	var pattern_mult: float = float(_ctrl._pattern_enemy_atk_mult)
	var enrage_mult: float = _ctrl.enrage_mult() if include_enrage else 1.0
	# P0-1 防霜/毒减攻抵消：递增增益按加法叠在减攻系数上（增量不被减攻腰斩）；lv==0 时退化为原公式。
	var enrage_bonus: float = (enrage_mult - 1.0) if include_enrage else 0.0
	var effective_atk_factor: float = atk_down + enrage_bonus
	var eff_val: float = float(raw) * effective_atk_factor * _ctrl.boss_atk_mult * taken_mult * pattern_mult
	if _ctrl.charm_effects != null:
		eff_val *= _ctrl.charm_effects.enemy_atk_debuff_mult()
		eff_val *= _ctrl.charm_effects.incoming_damage_mult(include_enrage)
	return int(round(eff_val))


# Sprint 1A：统计非冻结列的废铁/MISS 格数（供守律/深渊凝视口径）
func _charm_trash_count() -> int:
	var n := 0
	for c in range(mini(int(_ctrl.REELS), _ctrl.grid.size())):
		if _ctrl.frozen_cols.has(c) or _ctrl.grid[c].is_empty():
			continue
		var s: SymbolData = _ctrl.grid[c][0]
		if s == null or String(s.kind) == "trash":
			n += 1
	return n


func enemy_deal_damage(raw: int, reason: String = "attack", src_tag: String = "", attack_element: String = "", pierce_pct: float = -1.0) -> void:
	var atk_down = 1.0 - min(0.5, _ctrl.enemy_status.get("frost", 0) * 0.2 + _ctrl.enemy_status.get("poison", 0) * 0.2)
	# 2026-11-12 Step 1：易伤在敌人→玩家唯一伤害闸口折算（+25%）。
	var taken_mult: float = _ctrl.debuffs.taken_mult() if _ctrl.debuffs != null else 1.0
	var pattern_mult: float = float(_ctrl._pattern_enemy_atk_mult)
	# W1/C8：走单一真源，避免 HUD 与闸口各算一份公式而漂移。
	# W5：软狂暴只作用于直接攻击（reason=="attack"），DoT/反弹不吃「基础 ATK」倍率。
	var eff = enemy_attack_effective(raw, reason == "attack")
	if pattern_mult < 1.0:
		_ctrl.hud._log("❄ 霜封：敌人攻击 ×%s" % ElementCounter.fmt_mult(pattern_mult))
	if taken_mult != 1.0:
		_ctrl.hud._log("🩸 易伤：承伤 ×%s" % ElementCounter.fmt_mult(taken_mult))
	if _ctrl.boss_atk_mult != 1.0:
		_ctrl.hud._log("🔒 呓语强化：敌人攻击 ×%s" % ElementCounter.fmt_mult(_ctrl.boss_atk_mult))
	if atk_down < 1.0:
		_ctrl.hud._log("敌人被削弱：攻击×%s" % ElementCounter.fmt_mult(atk_down))
	if reason == "attack" and _ctrl.charm_effects != null:
		var c_dr: float = _ctrl.charm_effects.incoming_damage_mult(true) * _ctrl.charm_effects.enemy_atk_debuff_mult()
		if c_dr < 0.999:
			_ctrl.hud._log("✦ 护符减伤：本次敌攻 ×%s" % ElementCounter.fmt_mult(c_dr))
	# W14-E2（E0 §5.2 / §2.3）：守护倍率只作用于可格挡部分（eff），且每段命中前独立判盾。
	# 穿透旁路（enemy_system._do_attack）不经过这里，天然不吃守护；DoT/反弹 reason != attack 也不吃。
	var elem := attack_element if ElementCounter.is_valid_element(attack_element) else "none"
	var ward := "none"
	var ward_mult := 1.0
	if reason == "attack" and _ctrl.player_shield > 0 and String(_ctrl.ward_element) != "none":
		ward = String(_ctrl.ward_element)
		ward_mult = ElementCounter.ward_multiplier(elem, ward)
	var adjusted: int = eff
	if not is_equal_approx(ward_mult, 1.0):
		adjusted = int(round(float(eff) * ward_mult))
		_ctrl.hud._log("🛡 %s攻击 × %s守护（%s）= %d" % [
			ElementCounter.label(elem), ElementCounter.label(ward),
			ElementCounter.fmt_mult(ward_mult), adjusted])
	# P0-1 递增穿盾闸口内拆分（不走额外扣血旁路）：pierce_dmg 直击 HP，shieldable 走护盾吸收；
	# 恒等式 blocked + dealt == adjusted（护盾任意值均成立），与 HUD 预告 enemy_attack_effective 严格一致。
	var p_pct := 0.0
	if reason == "attack":
		p_pct = pierce_pct if pierce_pct >= 0.0 else _ctrl.enrage_pierce_pct()
		p_pct = clampf(p_pct, 0.0, 0.80)
	var pierce_dmg: int = clampi(int(round(float(adjusted) * p_pct)), 0, adjusted) if p_pct > 0.0 else 0
	var shieldable: int = maxi(0, adjusted - pierce_dmg)
	var blocked = min(_ctrl.player_shield, shieldable)
	_ctrl.player_shield -= blocked
	if int(_ctrl.player_shield) <= 0:
		_ctrl.player_shield = maxi(0, int(_ctrl.player_shield))
		_ctrl.ward_element = "none"   # Sprint 2C：多段攻击中间破盾即刻失效，后续段不再吃旧守护
		_ctrl.invalidate_state()
	if int(blocked) > 0 and _ctrl.get("_unlock_system") != null:
		_ctrl._unlock_system.record_blocked(int(blocked))
	var dealt: int = pierce_dmg + maxi(0, shieldable - blocked)
	# W14-E3：盾破归因——本段吃了守护且把护盾打空，后续段将按无守护结算。
	if ward != "none" and reason == "attack" and int(_ctrl.player_shield) == 0:
		_ctrl.hud._log("🛡 护盾被打空：守护失效，后续段按无守护结算")
	var hp_before_hit := int(_ctrl.player_hp)   # P0：扣血前 HP，供 HUD 显示影子值（不反推，避免乘区误差）
	_ctrl.player_hp -= dealt
	# Sprint 1A：受直接攻击后置钩子（石屑反伤 / 勇者之证锁血）；锁血拉回 HP 时同步真实净失血供预览与账本
	if reason == "attack" and _ctrl.charm_effects != null:
		var shield_before_hit: int = int(_ctrl.player_shield) + int(blocked)
		var hp_lost_pre: int = maxi(0, hp_before_hit - int(_ctrl.player_hp))
		_ctrl.charm_effects.on_player_incoming_damage(adjusted, shield_before_hit, int(blocked), hp_lost_pre)
		dealt = maxi(0, hp_before_hit - int(_ctrl.player_hp))
	# N-03：闸口分解值顺带记入只读账本（eff=原始攻击/adjusted=守护后/blocked=盾挡/dealt=HP损失）。
	# 只记 reason=="attack"——DoT/反弹是即时伤害、无「攻击前预览」，不入账避免污染。
	# 多段攻击（主攻击+追加）均走 attack，由 add_player_segment 聚合，hp_before 只在第一段记录。
	if reason == "attack" and _ctrl.damage_preview != null:
		_ctrl.damage_preview.add_player_segment(hp_before_hit, eff, blocked, dealt,
			adjusted, elem, ward, ward_mult, pierce_dmg)
	if reason == "attack" and _ctrl.circuit_system != null:
		var csb = _ctrl.circuit_system
		var fb_trigs: Array = csb.try_trigger("full_block") if (int(blocked) > 0 and int(dealt) == 0 and csb.equipped.has("circuit_full_block_counter")) else []
		var wr_trigs: Array = csb.try_trigger("ward_reflect") if (ward != "none" and is_equal_approx(ward_mult, ElementCounter.WARD_RESIST_MULT) and csb.equipped.has("circuit_ward_reflect")) else []
		csb.begin_resolve()
		for fb_id in fb_trigs:
			var fb_val: float = csb.value_of(fb_id, "damage")
			apply_enemy_damage(fb_val, true)
			_ctrl.hud._log("🔁 铁壁反震：护盾完全挡下攻击，反弹 %d 点伤害" % int(fb_val))
		for wr_id in wr_trigs:
			_apply_ward_reflect(ward, csb.value_of(wr_id, "stacks"), csb.value_of(wr_id, "heal"), csb.value_of(wr_id, "pierce"))
		csb.end_resolve()
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_player_hit(adjusted, blocked, dealt)   # M1-06：意图出手/承伤/格挡
		_ctrl._telemetry.on_player_damage(dealt)              # W5：按房承伤
		_ctrl._telemetry.sample_player_hp(int(_ctrl.player_hp), int(_ctrl.player_hp_max))
	if dealt > 0:
		# 2026-11-16 P0：敌人真实出手时，数值同步结算，但掉血表现（血条/飘字/屏震）
		# 延后到命中帧才释放——先看到前摇动作，命中瞬间才掉血，消除「突然掉血」。
		# 冰系用 T_HIT 对齐喷气命中帧，其余用前摇末 ACT_WINDUP。
		if reason == "attack":
			if _ctrl.hud.animator != null:
				_ctrl.hud.animator.play_enemy_attack()   # t=0 前摇动作（前冲+玩家红闪）
			_ctrl.hud.hold_enemy_hit(dealt, String(_ctrl.enemy_element), hp_before_hit)   # 命中帧才掉血+飘字+屏震
		else:
			# P0/P1/P2：DoT/反弹用元素色 + 来源标签 + 慢速档，与敌人攻击红字快弹分离（不播攻击动作，避免误读「敌人又打一次」）
			var tag: String = src_tag if src_tag != "" else ("↩ 反弹" if reason == "reflect" else "☣ 持续")
			_ctrl.hud._popup("%s -%d" % [tag, dealt], _dot_pop_color(tag), _ctrl.hud._player_sprite_anchor(), true)
	# P1：日志按来源分类——原来所有 reason 都写「敌人攻击」，DoT/反弹也被误记成敌人出手
	var log_tag: String = src_tag if src_tag != "" else ("敌人攻击" if reason == "attack" else ("↩ 反弹" if reason == "reflect" else "☣ 状态侵蚀"))
	if pierce_dmg > 0:
		_ctrl.hud._log("%s %d（盾挡 %d，受 %d，递增穿盾直击 %d/%d%%）" % [
			log_tag, adjusted, blocked, dealt, pierce_dmg, int(round(p_pct * 100.0))])
	else:
		_ctrl.hud._log("%s %d（盾挡 %d，受 %d）" % [log_tag, adjusted, blocked, dealt])
	# 石屑之心（信物）：反弹 thorns×原始攻击 给敌人（穿透护甲直击 HP；被剥夺时失效）
	var thorns: float = _ctrl.charm_thorns if _ctrl.deprived_level < 1 else 0.0
	if thorns > 0.0 and dealt > 0:
		var thorns_dmg := int(round(float(eff) * thorns))
		if thorns_dmg > 0:
			apply_enemy_damage(thorns_dmg, true)
			_ctrl.hud._log("🪨 石屑反弹：%d 伤害" % thorns_dmg)


# 对敌人造成伤害（先破甲后掉血）：非穿透先扣护甲、溢出进 HP；穿透直接扣 HP。返回实际造成的总值。
# N-03：在本唯一变更点顺带记分解值（只读账本），UI/测试不再重算——这是「预览 = 结算」的保证。
func _apply_ward_reflect(ward: String, stacks: float, heal_amt: float, pierce_amt: float) -> void:
	match ward:
		"fire":
			_ctrl.add_enemy_status("burn", int(stacks))
		"ice":
			_ctrl.add_enemy_status("frost", int(stacks))
		"poison":
			_ctrl.add_enemy_status("poison", int(stacks))
		"light":
			_ctrl.player_hp = mini(int(_ctrl.player_hp_max), int(_ctrl.player_hp) + int(heal_amt))
		"dark":
			apply_enemy_damage(pierce_amt, true)
	_ctrl.hud._log("🔁 元素护幕反制：%s 护幕触发额外反制效果" % ElementCounter.label(ward))


func apply_enemy_damage(amount: float, pierce: bool) -> float:
	# W6：敌人侧易伤（余烬傀儡失衡）在玩家→敌人唯一伤害口径上折算。
	# 阶段 1：倍率由 DuelController.enemy_vulnerable_taken_mult 参数化（默认 1.25，余烬 1.30）。
	if int(_ctrl.enemy_vulnerable_turns) > 0:
		amount *= float(_ctrl.enemy_vulnerable_taken_mult)
	if _ctrl.charm_effects != null:
		amount *= _ctrl.charm_effects.damage_taken_mult()   # Sprint 1A：碎甲易伤 / 霜核本回合剩余增伤
	var dmg = max(0, int(round(amount)))
	if dmg <= 0:
		return 0.0
	if pierce:
		var hp_before: int = int(_ctrl.enemy_hp)
		# 2026-12-01：致死钳零——负血没有语义（死亡判定全用 <= 0），且会以 after 值
		# 漏进 damage_ledger，被血条/飘字/统计读到。血锁不受影响：hp_floor 仍是
		# 「先扣、再 maxi(floor, hp) 拉回」。
		# W11b F4：先写入本次伤害后的 HP（可为 0），再同步 P2/P3 阶段并执行血锁钳 1；
		# after 取收口后的真实值，禁止跨阈值先归 0 再锁。
		_ctrl.enemy_hp = maxi(0, _ctrl.enemy_hp - dmg)
		_ctrl.sync_phase_before_clamp()
		# T4：穿透段——before 为加之前真实 HP，after 为扣除后真实 HP（账本不重算）。
		_ctrl.damage_ledger.record("pierce", dmg, hp_before, int(_ctrl.enemy_hp), "", "none", "apply_enemy_damage")
		_turn_enemy_pierce_damage += dmg   # 穿透伤害（直击 HP，不吃护甲）
		_turn_enemy_hp_direct += dmg
		return float(dmg)
	var to_armor = min(_ctrl.enemy_armor, float(dmg))
	_ctrl.enemy_armor -= to_armor
	_turn_enemy_armor_consumed += int(to_armor)   # 非穿透伤害真正吃掉的护甲
	var to_hp = dmg - to_armor
	var hp_before: int = int(_ctrl.enemy_hp)
	# 2026-12-01：同上，常规伤害同样钳到 0（hp_before 仍在减之前取）。
	# W11b F4：同一收口——写入后立即同步阶段并血锁钳 1。
	_ctrl.enemy_hp = maxi(0, _ctrl.enemy_hp - to_hp)
	_ctrl.sync_phase_before_clamp()
	# T4：破甲后真正进 HP 的部分才记账（amount=to_hp，不是总伤害），保证飘字与血条一致。
	if to_hp > 0:
		_ctrl.damage_ledger.record("hit", int(to_hp), hp_before, int(_ctrl.enemy_hp), "", "none", "apply_enemy_damage")
	_turn_enemy_hp_direct += int(to_hp)
	return float(dmg)


# 反制即爆发（Plan C）：
# · "special" = 通用破甲：清空敌人护甲，开启「伤害直击 HP」的爆发窗口（所有敌人通用破绽）。
# · "element" = 进阶核爆：同族符号的克制连线，除破甲外再追加一次直接打血（穿透）的核爆伤害。
func on_counter(kind: String, pierce_need: int = 3, acc: Dictionary = {}) -> void:
	if _ctrl.enemy_armor > 0:
		var cleared := int(_ctrl.enemy_armor)
		_turn_armor_cleared += cleared   # Step 4：结果反馈报真实破甲量
		var tag := "special %s破甲" % ("三连" if pierce_need >= 3 else "二连")
		_ctrl.hud._log("💥 %s！护甲清零（%d）" % [tag if kind == "special" else "克制同族连线", cleared])
		_ctrl.enemy_armor = 0
		if not acc.is_empty():
			acc["armor_broken"] = true   # G4-3：供回路"破甲余波"事件监听（原始事件，非回路追加）
		if _ctrl._career != null:
			_ctrl._career.note_armor_break()   # G6-01：仅记录 BOSS 房破甲（不改结算）
		_ctrl.notify_armor_break()   # 2026-11-12 Step 1：腐蚀解除 + gimmick「首次破甲」触发
	if kind == "element":
		var burst = int(_ctrl.enemy_hp_max * DuelController.BALANCE.counter_burst_pct)
		if burst > 0:
			_turn_counter_burst += burst   # Step 4：核爆与连线伤害分开报
			apply_enemy_damage(burst, true)
			if _ctrl._telemetry != null:
				_ctrl._telemetry.on_counter_burst(burst)
			if not acc.is_empty():
				acc["pending_enemy_pops"].append({"text": "💥克制核爆!-%d" % burst, "color": Palette.POP_DAMAGE})
			else:
				_ctrl.hud._popup("💥克制核爆!-%d" % burst, Palette.POP_DAMAGE, _ctrl.hud._enemy_sprite_anchor())
			_ctrl.hud._log("⚡ 克制同族连线触发核爆：%d 伤害（穿透护甲）" % burst)
	if _ctrl.hud.animator != null:
		_ctrl.hud.animator.play_counter(kind)


# 敌人 DoT 状态结算（灼烧/毒/霜冻…，含元素克制与状态护符乘区；衰减由 StatusDef.decay 定义）
# 2026-11-16 DoT 相位：结算时先把「本回合新挂、尚未到期」的 pending 层从 enemy_status 摘出，
# 只用可结算层算伤害与衰减，结算后再放回。这样结算中/敌人回合挂的层从下一回合起才跳伤害，
# 与玩家 debuff 的 turn_resolved 规则对称；而减攻/牌谱即时结算/HUD 全程读的是完整 enemy_status。
func tick_status() -> int:
	var restored: Dictionary = {}   # st -> 摘出的 pending 层数（结算后放回）
	for st in _ctrl.enemy_status_pending.keys():
		var hold: int = int(_ctrl.enemy_status_pending[st])
		if hold > 0 and _ctrl.enemy_status.has(st):
			var cur: int = int(_ctrl.enemy_status[st])
			var taken: int = mini(hold, cur)
			restored[st] = taken
			_ctrl.enemy_status[st] = cur - taken
			if _ctrl.enemy_status[st] <= 0:
				_ctrl.enemy_status.erase(st)
	var dot = 0
	# P0：按状态类型分别记标签+伤害，供分类飘字；总扣血仍是各行之和，数值口径完全不变。
	var dot_pops: Array = []
	for st in _ctrl.enemy_status.keys():
		var base = _ctrl.status_system.status_base(st)
		var mult = ElementCounter.multiplier(_ctrl.status_system.status_element(st), _ctrl.enemy_element)
		# T2 状态护符：DoT 伤害乘倍率（状态叠加轴投资；无名虚空剥夺时 ×1.0）；T23：衰减率由 StatusDef.decay 定义
		# 2026-09-29：原全局 status_dmg_mult=3.0 已等值折入 StatusDef.base（burn 12 / poison 9），base 即实跳伤害
		var status_boost: float = _ctrl.charm_status_boost if _ctrl.deprived_level < 1 else 1.0
		var sd: StatusDef = _ctrl.status_system.status_def(st)
		var stacks: int = int(_ctrl.enemy_status[st])
		var one: int = int(round(stacks * base * mult * status_boost))
		dot += one
		var tag: String = ("%s %s" % [sd.icon, sd.name]) if sd != null else "☣ 状态"
		var elem: String = sd.element if sd != null else "none"
		if one > 0:
			dot_pops.append([tag, one, elem])
		# L3 §6.2：层数阈值爆发——伤害型状态(base>0)叠到阈值时一次性爆发并消耗层数。
		# 只对 DoT 生效（frost base=0 是减攻控制，不参与）。爆发吃同一克制倍率，独立于本回合普通 tick。
		# L3 §6.3 遗物联动：毒腺囊(dot_amp)每层降阈值1（下限4，更快爆发）；锋锐/霜核(damage_bonus)
		# 给爆发加 flat（power_bonus×2）；虚空回响(status_boost)已乘进爆发公式，天然强化。
		var effective_threshold: int = maxi(4, int(DuelController.BALANCE.dot_burst_threshold) - int(_ctrl.charm_dot_amp))
		if base > 0.0 and stacks >= effective_threshold:
			var burst_flat: int = int(_ctrl.charm_power_bonus) * 2 if _ctrl.deprived_level < 1 else 0
			var burst: int = int(round(stacks * base * mult * status_boost * DuelController.BALANCE.dot_burst_mult)) + burst_flat
			dot += burst
			dot_pops.append([("💥 %s 爆发" % (sd.name if sd != null else st)), burst, elem])
			_ctrl.hud._log("💥 %s 爆发！%d 层 → %d 伤害" % [sd.name if sd != null else st, stacks, burst])
			stacks = max(0, stacks - int(DuelController.BALANCE.dot_burst_consume))
		# 衰减（爆发消耗已计入 stacks）
		stacks = max(0, stacks - (sd.decay if sd != null else 1))
		_ctrl.enemy_status[st] = stacks
		if stacks <= 0:
			_ctrl.enemy_status.erase(st)
	# 放回未到期层：它们本回合不跳伤害、不衰减，从下一回合起进入结算
	for st in restored.keys():
		_ctrl.enemy_status[st] = int(_ctrl.enemy_status.get(st, 0)) + int(restored[st])
	if dot > 0:
		# T4：按 dot_pops 顺序逐条扣血并逐条记账（原先一次性 enemy_hp -= dot）。
		# 总数 dot 不变、_career.note_status_damage(dot) 仍用总数。
		# 2026-12-01：致死钳零——原先「允许中途为负、UI 端 clamp」的做法已废止：
		# 负值会以 after 值进 damage_ledger，且被 smoke_root 的非负飞检抓到。
		var hp_now: int = int(_ctrl.enemy_hp)
		for pop in dot_pops:
			var one: int = int(pop[1])
			if one <= 0:
				continue
			var pop_tag: String = String(pop[0])
			var pop_elem: String = String(pop[2])
			var before: int = hp_now
			hp_now = maxi(0, hp_now - one)
			_ctrl.enemy_hp = hp_now
			# W11b F4：DoT 同样先同步阶段、再血锁钳 1；游标同步为收口后的真实值，
			# 后续段不会再从 0 继续扣（记账 before/after 均为真实值）。
			_ctrl.sync_phase_before_clamp()
			hp_now = int(_ctrl.enemy_hp)
			var kind: String = "dot_burst" if pop_tag.contains("爆发") else "dot"
			_ctrl.damage_ledger.record(kind, one, before, hp_now, pop_tag, pop_elem, "tick_status")
		if _ctrl._career != null:
			_ctrl._career.note_status_damage(dot)   # G6-01：仅记录 BOSS 房状态伤害（不改结算）
		# T4 表现去重：DoT 标签/元素已随事件进账本，飘字统一由 play_damage_events 按 tag 弹出，
		# 这里不再 _popup，避免同一段被弹两次。
		_ctrl.hud._log("状态结算 %d 伤害（灼烧/毒·含克制）" % dot)
	if dot > 0 and _ctrl.get("_unlock_system") != null:
		_ctrl._unlock_system.record_status_damage(dot)
	if dot > 0 and _ctrl.charm_effects != null:
		_ctrl.charm_effects.on_dot_ticked(dot)   # Sprint 1A：虚空回响 DoT 35% 转盾 / 毒腺爆裂检查
	return dot
