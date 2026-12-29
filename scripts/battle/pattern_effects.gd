extends RefCounted

# ============================================================================
# PatternEffects —— 牌谱效果执行（2026-11-15，转轮凑牌 Step 2）
# 方案：docs/转轮凑牌战斗重构_24种牌型与制作执行方案_2026-11-15.md §6
#
# 铁律：
#   1. 所有效果只写「本轮累计器」acc，不重新调用符号结算、不递归触发自身；
#   2. 追加伤害一律进 acc["dmg"] / acc["pierce"]，不再经过 contribute；
#   3. 每条效果都要在 acc["lines"] 留一行，让玩家看得见为什么多了这一下。
#
# Step 2 实装范围：S01–S03、S05、S06（S04 依赖毒层标准结算的口径，见 TODO）。
# ============================================================================

const EFFECT_LABELS := {
	"flame_resonance": "烈焰共鸣",
	"venom_queen": "毒后之刺",
	"sunforged": "日铸圣耀",
	"frost_seal": "霜封连携",
	"venom_burst": "毒爆连携",
	"holy_volley": "黎明圣辉",
	"shadow_execution": "暗影处刑",
	"plain_grind": "无锋磨砺",
	"bulwark_synergy": "坚壁协同",
	"frostfire_dual": "冰火二重",
	"pyro_venom_burst": "爆燃毒爆",
	"frost_dark_shatter": "冻蚀碎甲",
	"solar_eclipse": "日月蚀",
	"solar_flame_purge": "烈阳净灼",
	"venom_frost_haze": "迟滞剧毒",
	"elem_strike": "元素追击",
	"meteor_break": "陨星破甲",
	"stone_support": "碎石收益",
	"power_support": "增伤术式",
	"defense_support": "防御术式",
	"recovery_support": "恢复术式",
	"gold_bullet": "黄金弹",
	"scrap_gold": "垃圾淘金",
	"missed_shield": "漏网之盾",
	"scrap_bulwark": "废铁壁垒",
	"last_stand": "绝地反击",
}


# P1-B：牌谱参数的 Run 级覆盖视图。只代理效果函数用到的 4 个字段，
# effect_params = 原 .tres 参数 + 本局 override（ delta 叠加），不污染共享资源。
class ParamOverrideView:
	extends RefCounted
	var effect_id: String = ""
	var effect_params: Dictionary = {}
	var name: String = ""
	var unlock_paths: Array[String] = []


# 合并本局覆盖：controller.pattern_param_overrides[pattern_id] = {param_key: delta}
static func _apply_overrides(pattern, ctx: Dictionary):
	var ctrl = ctx.get("ctrl", null)
	var overrides: Dictionary = {} if ctrl == null else ctrl.pattern_param_overrides
	var pid := String(pattern.id)
	var merged: Dictionary = (pattern.effect_params as Dictionary).duplicate(true)
	if overrides.has(pid):
		for key in overrides[pid]:
			var base_val = merged.get(key, 0.0)
			var delta = (overrides[pid] as Dictionary)[key]
			# 保持原参数类型：整数参数用整数加，浮点用浮点加
			if base_val is int:
				merged[key] = int(base_val) + int(delta)
			else:
				merged[key] = float(base_val) + float(delta)
	if merged == pattern.effect_params:
		return pattern   # 无覆盖，直接用原对象（零开销路径）
	var view := ParamOverrideView.new()
	view.effect_id = String(pattern.effect_id)
	view.name = String(pattern.name)
	view.unlock_paths = pattern.unlock_paths
	view.effect_params = merged
	return view


static func apply(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	pattern = _apply_overrides(pattern, ctx)
	var eid := String(pattern.effect_id)
	match eid:
		"flame_resonance":
			_flame_resonance(acc, pattern, ctx)
		"frostfire_dual":
			_frostfire_dual(acc, pattern, ctx)
		"pyro_venom_burst":
			_pyro_venom_burst(acc, pattern, ctx)
		"frost_dark_shatter":
			_frost_dark_shatter(acc, pattern, ctx)
		"solar_eclipse":
			_solar_eclipse(acc, pattern, ctx)
		"solar_flame_purge":
			_solar_flame_purge(acc, pattern, ctx)
		"venom_frost_haze":
			_venom_frost_haze(acc, pattern, ctx)
		"holy_volley":
			_holy_volley(acc, pattern, ctx)
		"venom_burst":
			_venom_burst(acc, pattern, ctx)
		"venom_queen":
			_venom_queen(acc, pattern, ctx)
		"sunforged":
			_sunforged(acc, pattern, ctx)
		"frost_seal":
			_frost_seal(acc, pattern, ctx)
		"shadow_execution":
			_shadow_execution(acc, pattern, ctx)
		"plain_grind":
			_plain_grind(acc, pattern, ctx)
		"bulwark_synergy":
			_bulwark_synergy(acc, pattern, ctx)
		"power_support":
			_power_support(acc, pattern, ctx)
		"elem_strike":
			_elem_strike(acc, pattern, ctx)
		"meteor_break":
			_meteor_break(acc, pattern, ctx)
		"stone_support":
			_stone_support(acc, pattern, ctx)
		"defense_support":
			_defense_support(acc, pattern, ctx)
		"recovery_support":
			_recovery_support(acc, pattern, ctx)
		"gold_bullet":
			_gold_bullet(acc, pattern, ctx)
		"scrap_gold":
			_scrap_gold(acc, pattern, ctx)
		"missed_shield":
			_missed_shield(acc, pattern, ctx)
		"scrap_bulwark":
			_scrap_bulwark(acc, pattern, ctx)
		"last_stand":
			_last_stand(acc, pattern, ctx)
		_:
			return
	if acc.has("lines"):
		acc["lines"].append("   ✦ 牌谱「%s」已触发" % String(pattern.name))


# S01：本轮火系伤害 +25%；燃烧额外 +1 层。
# 「火系伤害」取 dmg_by_elem.fire（含穿透部分），加成只写入 acc["dmg"]，不重算。
# 2026-12-01（SIG_W01_INFERNO）：可选 pierce_ratio（默认 0.0）。
#   加成照旧先追加；ratio>0 时把「火伤普通伤害桶 + 本次加成」的该比例从普通伤害搬到穿透，
#   同额扣 acc["dmg"] 与 dmg_bucket_by_elem["fire"]，转换不改变总伤害。
#   只搬桶里实际存在的普通伤害（take 不超过桶），避免桶变负。默认 0 时逐字不变。
static func _flame_resonance(acc: Dictionary, pattern, _ctx: Dictionary) -> void:
	var mult := float(pattern.effect_params.get("damage_mult", 1.25))
	var fire := float((acc["dmg_by_elem"] as Dictionary).get("fire", 0.0))
	var pierce_ratio := float(pattern.effect_params.get("pierce_ratio", 0.0))
	if fire > 0.0 and mult > 1.0:
		var bonus := fire * (mult - 1.0)
		acc["dmg"] = float(acc["dmg"]) + bonus
		if acc.has("lines"):
			acc["lines"].append("   🔥 烈焰共鸣：火系伤害 +%d%%（+%d）" % [
				int(round((mult - 1.0) * 100.0)), int(round(bonus))])
		if pierce_ratio > 0.0:
			var bucket: Dictionary = acc["dmg_bucket_by_elem"]
			var bucket_fire := float(bucket.get("fire", 0.0))
			var take := minf((bucket_fire + bonus) * pierce_ratio, bucket_fire)
			if take > 0.0:
				bucket["fire"] = bucket_fire - take
				acc["dmg"] = float(acc["dmg"]) - take
				acc["pierce"] = float(acc["pierce"]) + take
				if acc.has("lines"):
					acc["lines"].append("   🔥 烈焰共鸣：火伤普通伤害 %d%% 转穿透（%d）" % [
						int(round(pierce_ratio * 100.0)), int(round(take))])
	_add_status(acc, "burn", int(pattern.effect_params.get("burn_extra", 0)))


# S02：火、冰伤害的 20% 转穿透；燃烧与霜冻各 +1 层。
# 只从「真正进了 acc["dmg"] 的那部分」转移，避免把本来就在 pierce 里的伤害算两次。
static func _frostfire_dual(acc: Dictionary, pattern, _ctx: Dictionary) -> void:
	var ratio := float(pattern.effect_params.get("pierce_ratio", 0.2))
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	var moved := 0.0
	for e in ["fire", "ice"]:
		var part := float(bucket.get(e, 0.0))
		if part <= 0.0:
			continue
		var take := part * ratio
		bucket[e] = part - take
		acc["dmg"] = float(acc["dmg"]) - take
		moved += take
	if moved > 0.0:
		acc["pierce"] = float(acc["pierce"]) + moved
		if acc.has("lines"):
			acc["lines"].append("   ❄️ 冰火二重：火冰伤害 %d%% 转穿透（%d）" % [
				int(round(ratio * 100.0)), int(round(moved))])
	_add_status(acc, "burn", int(pattern.effect_params.get("burn_extra", 0)))
	_add_status(acc, "frost", int(pattern.effect_params.get("frost_extra", 0)))


# Sprint 2A：W04 简化为任意光系双伤+武器，齐射改读当前已装备光系武器基础攻击之和（不再绑死两件具体武器）。
static func _holy_volley(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ratio := float(pattern.effect_params.get("attack_ratio", 0.5))
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var total_atk := 0.0
	for wp in ctrl.selected_loadout:
		var wd = load(String(wp))
		if wd != null and String(wd.get("element")) == "light":
			total_atk += float(ctrl.weapon_power(String(wp)))
	if total_atk <= 0.0:
		return
	var extra := total_atk * ratio
	acc["pierce"] = float(acc["pierce"]) + extra
	if acc.has("lines"):
		acc["lines"].append("   🌅 黎明圣辉：追加穿透齐射 %d（光武攻击和 %d ×%d%%）" % [
			int(round(extra)), int(round(total_atk)), int(round(ratio * 100.0))])


# W02 霜封连携：霜冻 +2；目标已有至少 threshold 层霜冻时，本次敌方攻击 ×mult。
# 「敌方攻击 ×0.8」写进 controller 的回合乘区，由 enemy_deal_damage 这个唯一闸口读取。
static func _frost_seal(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	_add_status(acc, "frost", int(pattern.effect_params.get("frost_extra", 2)))
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var now := int(ctrl.enemy_status.get("frost", 0)) + int(pattern.effect_params.get("frost_extra", 2))
	var threshold := int(pattern.effect_params.get("threshold", 4))
	if now < threshold:
		return
	var mult := float(pattern.effect_params.get("enemy_atk_mult", 0.8))
	ctrl._pattern_enemy_atk_mult = float(ctrl._pattern_enemy_atk_mult) * mult
	if acc.has("lines"):
		acc["lines"].append("   ❄ 霜封连携：霜冻 %d 层（≥%d），本次敌方攻击 ×%d%%" % [
			now, threshold, int(round(mult * 100.0))])


# W05 暗影处刑：两张暗系伤害的 20% 转穿透；目标 HP 低于 35% 时提高到 35%。
# 只从「真正进了 acc["dmg"] 的暗伤害」里搬，避免与已在 pierce 的部分重复。
static func _shadow_execution(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	var dark := float(bucket.get("dark", 0.0))
	if dark <= 0.0:
		return
	var hp_max := float(ctrl.enemy_hp_max)
	var ratio := float(pattern.effect_params.get("pierce_ratio", 0.2))
	var exec_th := float(pattern.effect_params.get("exec_threshold", 0.35))
	if hp_max > 0.0 and float(ctrl.enemy_hp) / hp_max < exec_th:
		ratio = float(pattern.effect_params.get("exec_ratio", 0.35))
	var take := dark * ratio
	bucket["dark"] = dark - take
	acc["dmg"] = float(acc["dmg"]) - take
	acc["pierce"] = float(acc["pierce"]) + take
	if acc.has("lines"):
		acc["lines"].append("   🌑 暗影处刑：暗系伤害 %d%% 转穿透（%d）" % [
			int(round(ratio * 100.0)), int(round(take))])


# W06 无锋磨砺：本轮无元素武器伤害 +20%。
# 「至少两个来源」在条件层暂未强制（solver 只保证不同牌），这里用 source_dmg 记录参与来源数。
static func _plain_grind(acc: Dictionary, pattern, _ctx: Dictionary) -> void:
	var mult := float(pattern.effect_params.get("damage_mult", 1.2))
	var none_dmg := float((acc["dmg_by_elem"] as Dictionary).get("none", 0.0))
	if none_dmg <= 0.0 or mult <= 1.0:
		return
	var bonus := none_dmg * (mult - 1.0)
	acc["dmg"] = float(acc["dmg"]) + bonus
	if acc.has("lines"):
		acc["lines"].append("   ⚔ 无锋磨砺：无元素伤害 +%d%%（+%d）" % [
			int(round((mult - 1.0) * 100.0)), int(round(bonus))])


# W09 坚壁协同：铁斩伤害 ×1.25（只追加差值），铁誓护盾 +2。
# 铁斩伤害从只读账 acc["dmg_by_sym"] 按符号资源路径读取；不读取其它牌谱账本。
static func _bulwark_synergy(acc: Dictionary, pattern, _ctx: Dictionary) -> void:
	var mult := float(pattern.effect_params.get("damage_mult", 1.25))
	var shield_extra := int(pattern.effect_params.get("shield_extra", 2))
	var iron := float((acc["dmg_by_sym"] as Dictionary).get("res://resources/symbols/iron_slash.tres", 0.0))
	if iron > 0.0 and mult > 1.0:
		var bonus := iron * (mult - 1.0)
		acc["dmg"] = float(acc["dmg"]) + bonus
		if acc.has("lines"):
			acc["lines"].append("   🛡 坚壁协同：铁斩伤害 ×%d%%（+%d）" % [
				int(round(mult * 100.0)), int(round(bonus))])
	if shield_extra > 0:
		acc["shield"] = int(acc["shield"]) + shield_extra
		if acc.has("lines"):
			acc["lines"].append("   🛡 坚壁协同：铁誓护盾 +%d" % shield_extra)



# S04：中毒 +2 层；立即造成一次相当于标准毒结算 50% 的伤害，不消耗毒层。
#
# 「标准毒结算」的真实口径在 CombatSystem.tick_status()：
#     每跳 = 层数 × status_base("poison") × 元素倍率 × 状态护符乘区
# 这里按同一公式算「这次如果 tick 会打多少」，取 50% 作为即时伤害。
# 与 tick 的一处差别必须写明：tick 是 enemy_hp -= dot（完全裸伤害），而本效果走
# acc["pierce"]，会照常吃本轮强袭/增益/虚弱乘区——它是一次「穿透伤害」，
# 不是绕过结算的直扣。
static func _venom_burst(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var extra := int(pattern.effect_params.get("poison_extra", 2))
	_add_status(acc, "poison", extra)
	var ctrl = ctx.get("ctrl")
	if ctrl == null or ctrl.status_system == null:
		return
	var base := float(ctrl.status_system.status_base("poison"))
	if base <= 0.0:
		return
	# 结算时的层数 = 敌人现有毒层 + 本次新增（与 tick 读的 enemy_status 同源）
	var cur := int(ctrl.enemy_status.get("poison", 0))
	var total_stacks := cur + extra
	if total_stacks <= 0:
		return
	var mult: float = ElementCounter.multiplier("poison", String(ctrl.enemy_element))
	var boost := 1.0
	if int(ctrl.deprived_level) < 1:
		boost = float(ctrl.charm_status_boost)
	var full := float(total_stacks) * base * mult * boost
	var instant := full * float(pattern.effect_params.get("instant_ratio", 0.5))
	if instant <= 0.0:
		return
	acc["pierce"] = float(acc["pierce"]) + instant
	if acc.has("lines"):
		acc["lines"].append("   ☠ 毒爆连携：中毒 +%d 层，立即结算 %d（毒 tick %d ×%d%%，不消耗毒层）" % [
			extra, int(round(instant)), int(round(full)),
			int(round(float(pattern.effect_params.get("instant_ratio", 0.5)) * 100.0))])


# SIG_W03_VENOMQUEEN（2026-12-01）：回合开始中毒 ≥4 时消耗 2 层，
# 立即按「被消耗层数 × 标准毒伤 × 2 跳」结算穿透伤害。
# 口径与 _venom_burst 一致：status_base("poison") × 元素克制 × 状态护符乘区（无名虚空 ×1.0）。
# 状态快照只读 ctx["enemy_status_at_turn_start"]（CombatSystem 用 pending 相减得出），
# 因此本回合先上的毒不能反向触发签名。消耗写入 acc["pattern_status_consume"]，
# 由 CombatSystem 在牌谱落地阶段实际扣层并夹到 0，绝不出现负层。
static func _venom_queen(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var start_status: Dictionary = ctx.get("enemy_status_at_turn_start", {})
	var start_poison := int(start_status.get("poison", 0))
	if start_poison < 4:
		return   # 双保险：签名前条件已拦，这里不再结算
	var consume := mini(int(pattern.effect_params.get("consume", 2)), start_poison)
	var ticks := int(pattern.effect_params.get("ticks", 2))
	if consume <= 0 or ticks <= 0:
		return
	if not acc.has("pattern_status_consume"):
		acc["pattern_status_consume"] = {}
	var psc: Dictionary = acc["pattern_status_consume"]
	psc["poison"] = int(psc.get("poison", 0)) + consume
	var ctrl = ctx.get("ctrl")
	if ctrl == null or ctrl.status_system == null:
		return
	var base := float(ctrl.status_system.status_base("poison"))
	if base <= 0.0:
		return
	var mult: float = ElementCounter.multiplier("poison", String(ctrl.enemy_element))
	var boost := 1.0
	if int(ctrl.deprived_level) < 1:
		boost = float(ctrl.charm_status_boost)
	var instant := float(consume) * base * mult * boost * float(ticks)
	acc["pierce"] = float(acc["pierce"]) + instant
	if acc.has("lines"):
		acc["lines"].append("   ☠ 毒后之刺：消耗 %d 层中毒，立即结算 %d 跳标准毒伤（%d）" % [
			consume, ticks, int(round(instant))])


# SIG_W04_SUNFORGED（2026-12-01）：光伤 ×1.25（追加差值并同步补光桶），圣灼 +2。
# 「同步补桶」保证后续读 dmg_bucket_by_elem 的效果看到的是加成后的普通光伤。
static func _sunforged(acc: Dictionary, pattern, _ctx: Dictionary) -> void:
	var mult := float(pattern.effect_params.get("damage_mult", 1.25))
	var light := float((acc["dmg_by_elem"] as Dictionary).get("light", 0.0))
	if light > 0.0 and mult > 1.0:
		var bonus := light * (mult - 1.0)
		acc["dmg"] = float(acc["dmg"]) + bonus
		var bucket: Dictionary = acc["dmg_bucket_by_elem"]
		bucket["light"] = float(bucket.get("light", 0.0)) + bonus
		if acc.has("lines"):
			acc["lines"].append("   🌞 日铸圣耀：光系伤害 ×%d%%（+%d）" % [
				int(round(mult * 100.0)), int(round(bonus))])
	_add_status(acc, "holy_burn", int(pattern.effect_params.get("holy_burn_extra", 2)))


# T01 增伤术式：本轮**武器**伤害 +15%；不强化技能伤害，不复制武器牌谱。
# 技能伤害的 source_dmg 键自 T3 阶段 2 Q5 起为 "skill:<技能名>"，按前缀筛出扣掉；
# 旧的无来源符号路径键仍按 _skill_sym_kind 兜底识别。
# 2026-11-29 T04/T06：复用本效果，可选的 shield_extra（追加护盾）与 T05 的
# burn_extra（追加燃烧层数）。两者默认 0，T01 的伤害/护盾/状态输出逐字不变。
static func _power_support(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var label := String(pattern.name)
	var total := 0.0
	for e in (acc["dmg_by_elem"] as Dictionary):
		total += float(acc["dmg_by_elem"][e])
	var skill_sum := 0.0
	for k in (acc["source_dmg"] as Dictionary):
		var key := String(k)
		var is_skill := key.begins_with("skill:")
		if not is_skill and ctrl._skill_sym_kind != null and ctrl._skill_sym_kind.has(key):
			is_skill = true
		if is_skill:
			skill_sum += float(acc["source_dmg"][k])
	var weapon_dmg := maxf(0.0, total - skill_sum)
	var mult := float(pattern.effect_params.get("weapon_damage_mult", 1.15))
	if weapon_dmg > 0.0 and mult > 1.0:
		var bonus := weapon_dmg * (mult - 1.0)
		acc["dmg"] = float(acc["dmg"]) + bonus
		if acc.has("lines"):
			acc["lines"].append("   ✦ %s：武器伤害 +%d%%（+%d，技能伤害不计入）" % [
				label, int(round((mult - 1.0) * 100.0)), int(round(bonus))])
	var shield_extra := int(pattern.effect_params.get("shield_extra", 0))
	if shield_extra > 0:
		acc["shield"] = float(acc["shield"]) + float(shield_extra)
		if acc.has("lines"):
			acc["lines"].append("   🛡 %s：护盾 +%d" % [label, shield_extra])
	_add_status(acc, "burn", int(pattern.effect_params.get("burn_extra", 0)))


# T08/T09（2026-11-29）：按元素桶追加伤害与固定穿透。
# 只读 acc["dmg_by_elem"][element]，不读具体武器或符号；默认倍率 1.0 + 0 穿透 = no-op。
# 2026-11-29 修正：weapon_only=true 时改读 acc["weapon_dmg_by_elem"][element]，
# 不再放大本回合技能牌自身造成的伤害（T08 的 radiant_lance、T09 的 shadow_bolt 都是同元素伤害牌）。
# 2026-12-03：新增可选 status_id / status_extra（默认空/0 = 逐字不变），
# 供 SIG_W02_FROZENSPEAR 在冰伤加成后追加霜冻；现有 T08/T09/T10、SIG_W02_ICESTAFF 不声明即不受影响。
static func _elem_strike(acc: Dictionary, pattern, _ctx: Dictionary) -> void:
	var elem := String(pattern.effect_params.get("element", "none"))
	var mult := float(pattern.effect_params.get("damage_mult", 1.0))
	var flat := float(pattern.effect_params.get("pierce_flat", 0.0))
	var weapon_only := bool(pattern.effect_params.get("weapon_only", false))
	var status_id := String(pattern.effect_params.get("status_id", ""))
	var status_extra := int(pattern.effect_params.get("status_extra", 0))
	var label := String(pattern.name)
	var ledger: Dictionary = acc["weapon_dmg_by_elem"] if weapon_only else acc["dmg_by_elem"]
	var elem_dmg := float(ledger.get(elem, 0.0))
	if elem_dmg > 0.0 and mult > 1.0:
		var bonus := elem_dmg * (mult - 1.0)
		acc["dmg"] = float(acc["dmg"]) + bonus
		if acc.has("lines"):
			var elem_txt := "无元素" if elem == "none" else ElementCounter.label(elem) + "系"
			var kind_txt := "武器伤害" if weapon_only else "伤害"
			acc["lines"].append("   ✦ %s：%s%s +%d%%（+%d）" % [
				label, elem_txt, kind_txt, int(round((mult - 1.0) * 100.0)), int(round(bonus))])
	if flat > 0.0:
		acc["pierce"] = float(acc["pierce"]) + flat
		if acc.has("lines"):
			acc["lines"].append("   ✦ %s：穿透 +%d" % [label, int(round(flat))])
	if status_id != "" and status_extra > 0:
		_add_status(acc, status_id, status_extra)
		if acc.has("lines"):
			var st_txt := String(ComboCatalog.STATUS_LABELS.get(status_id, status_id))
			acc["lines"].append("   ✦ %s：追加%s +%d" % [label, st_txt, status_extra])


# T11 陨星破甲（2026-11-29）：只读武器普通伤害账，顺序固定。
#   W = Σ acc["weapon_dmg_by_elem"]（本效果生效前；技能伤害不入账）
#   1) 按元素份额追加 W×(mult−1) 普通伤害（同时补进 dmg_bucket_by_elem）；
#   2) 若回合开始护甲 >0：按元素份额把 (W×mult)×ratio 从普通伤害搬到穿透，
#      逐元素同时扣 dmg 与桶，保证桶与 dmg 一致（后续转穿透不会重复搬同一笔）；
#   3) 转换不改变总伤害；已有 pierce 不参与转换；攻击破甲后不重算（本效果只在攻击前结算一次）。
static func _meteor_break(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var label := String(pattern.name)
	var mult := float(pattern.effect_params.get("damage_mult", 1.1))
	var ratio := float(pattern.effect_params.get("pierce_ratio", 0.25))
	var shares: Dictionary = {}
	var w_total := 0.0
	for e in acc["weapon_dmg_by_elem"]:
		var part := float(acc["weapon_dmg_by_elem"][e])
		if part > 0.0:
			shares[String(e)] = part
			w_total += part
	if w_total <= 0.0:
		return
	var bonus_total := 0.0
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	for e in shares:
		var bonus := float(shares[e]) * (mult - 1.0)
		acc["dmg"] = float(acc["dmg"]) + bonus
		bucket[e] = float(bucket.get(e, 0.0)) + bonus
		bonus_total += bonus
	var ctrl = ctx.get("ctrl")
	var armor := 0 if ctrl == null else int(ctrl.enemy_armor)
	var moved_total := 0.0
	if armor > 0:
		for e in shares:
			var take := float(shares[e]) * mult * ratio
			acc["dmg"] = float(acc["dmg"]) - take
			bucket[e] = float(bucket.get(e, 0.0)) - take
			acc["pierce"] = float(acc["pierce"]) + take
			moved_total += take
	if acc.has("lines"):
		acc["lines"].append("   ☄ %s：武器普通伤害 +%d%%（+%d）" % [
			label, int(round((mult - 1.0) * 100.0)), int(round(bonus_total))])
		if moved_total > 0.0:
			acc["lines"].append("   ☄ %s：护甲 %d>0，%d 伤害转穿透（W×%d%%×%d%%）" % [
				label, armor, int(round(moved_total)),
				int(round(mult * 100.0)), int(round(ratio * 100.0))])


# T12 碎石收益（2026-11-29）：固定 +2 金币，不乘金币倍率、不写入清房发放。
# 只在牌谱结算这一个入口发放；acc["gold_gain"] 供表现层记账。
static func _stone_support(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var flat := int(pattern.effect_params.get("gold_flat", 2))
	if flat <= 0:
		return
	ctrl.gold += flat
	acc["gold_gain"] = int(acc.get("gold_gain", 0)) + flat
	if acc.has("lines"):
		acc["lines"].append("   🪨 %s：金币 +%d（固定值，不受金币倍率影响）" % [
			String(pattern.name), flat])


# U01 黄金弹（2026-11-29，异常赛道）：
# 用 solve_rule_assignment 的分配结果定位武器牌（不是「第一张 weapon 卡」的猜测）。
#   W = source_dmg[wid]（U 在 W/T 之前结算，此时尚未发生牌谱级转穿透）
#   1) 追加 W×20% 普通伤害，并补进该武器元素桶；
#   2) 把加成后的 W×1.2 的 10%（= W×12%）从普通伤害搬到穿透：
#      同步扣 acc["dmg"] 与该元素桶，同额加 acc["pierce"]。
# 净结果：总伤害 +20%W，普通 +8%W，穿透 +12%W；其它武器、技能伤害、已有穿透不参与。
static func _gold_bullet(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var assignment: Array = ctx.get("assignment", [])
	var conds: Array = (pattern.match_rule as Dictionary).get("all", [])
	if conds.is_empty() or assignment.size() != conds.size():
		return
	# 条件侧定位：U01 的武器条件是 kind=damage + source_kind=weapon。
	var weapon_card: Dictionary = {}
	for i in range(conds.size()):
		var cond: Dictionary = conds[i]
		if String(cond.get("kind", "")) == "damage" \
				and String(cond.get("source_kind", "")) == "weapon":
			weapon_card = assignment[i]
			break
	if weapon_card.is_empty():
		return
	var wid := String(weapon_card.get("source", ""))
	if wid == "":
		return
	var w := float((acc["source_dmg"] as Dictionary).get(wid, 0.0))
	if w <= 0.0:
		return
	var elem := String(weapon_card.get("element", "none"))
	if elem == "":
		elem = "none"
	var bonus_ratio := float(pattern.effect_params.get("bonus_ratio", 0.2))
	var pierce_ratio := float(pattern.effect_params.get("pierce_ratio", 0.1))
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	var bonus := w * bonus_ratio
	acc["dmg"] = float(acc["dmg"]) + bonus
	bucket[elem] = float(bucket.get(elem, 0.0)) + bonus
	var moved := w * (1.0 + bonus_ratio) * pierce_ratio
	acc["dmg"] = float(acc["dmg"]) - moved
	bucket[elem] = float(bucket.get(elem, 0.0)) - moved
	acc["pierce"] = float(acc["pierce"]) + moved
	if acc.has("lines"):
		acc["lines"].append("   🟡 %s：%s 普通伤害 +%d%%（+%d）；W×%d%%×%d%% 转穿透（%d）" % [
			String(pattern.name), wid, int(round(bonus_ratio * 100.0)), int(round(bonus)),
			int(round((1.0 + bonus_ratio) * 100.0)), int(round(pierce_ratio * 100.0)),
			int(round(moved))])


# U04 垃圾淘金（2026-11-29，异常赛道）：固定金币 +4、护盾 +3，不造成任何伤害。
# 固定值，不乘金币倍率；不写 acc["dmg"] / pierce / dmg_by_elem。
static func _scrap_gold(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var gold_flat := int(pattern.effect_params.get("gold_flat", 4))
	var shield_flat := int(pattern.effect_params.get("shield_flat", 3))
	if gold_flat > 0:
		ctrl.gold += gold_flat
		acc["gold_gain"] = int(acc.get("gold_gain", 0)) + gold_flat
	if shield_flat > 0:
		acc["shield"] = int(acc["shield"]) + shield_flat
	if acc.has("lines"):
		acc["lines"].append("   🗑️ %s：金币 +%d（固定值），护盾 +%d，不造成伤害" % [
			String(pattern.name), gold_flat, shield_flat])


# U02 漏网之盾（2026-11-30，异常赛道）：MISS + 护盾技能 + 武器 → 固定护盾 +10。
# 固定值，不随技能强度 / 敌方意图 / 护盾倍率缩放；不写任何伤害账。
static func _missed_shield(acc: Dictionary, pattern, _ctx: Dictionary) -> void:
	var shield_flat := int(pattern.effect_params.get("shield_flat", 10))
	if shield_flat <= 0:
		return
	acc["shield"] = int(acc["shield"]) + shield_flat
	if acc.has("lines"):
		acc["lines"].append("   🕸️ %s：护盾 +%d（固定值），不造成伤害" % [
			String(pattern.name), shield_flat])


# U03 废铁壁垒（2026-11-30，异常赛道）：废铁 + 护盾技能 + 武器 → 护盾 +8、金币 +1。
# 两项都是固定值，不乘金币倍率 / 护盾倍率；不写任何伤害账。
static func _scrap_bulwark(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var shield_flat := int(pattern.effect_params.get("shield_flat", 8))
	var gold_flat := int(pattern.effect_params.get("gold_flat", 1))
	if gold_flat > 0:
		ctrl.gold += gold_flat
		acc["gold_gain"] = int(acc.get("gold_gain", 0)) + gold_flat
	if shield_flat > 0:
		acc["shield"] = int(acc["shield"]) + shield_flat
	if acc.has("lines"):
		acc["lines"].append("   🧱 %s：护盾 +%d，金币 +%d（固定值），不造成伤害" % [
			String(pattern.name), shield_flat, gold_flat])


# 卡片 symbol 的 kind：兼容实盘 SymbolData 与测试里的 Dictionary 替身。
static func _symbol_kind(sym) -> String:
	if sym == null:
		return ""
	if sym is Dictionary:
		return String((sym as Dictionary).get("kind", ""))
	return String(sym.kind)


# U05 绝地反击（2026-11-30，异常赛道）：MISS×2 + 攻击技能牌 → 该技能伤害 +50%。
# 用 solve_rule_assignment 的分配结果定位那张技能牌，D 只读
# source_dmg["skill:<id>"]（不是「技能伤害总和」，同回合多技能时不会放大别的技能）。
# 追加部分进 acc["dmg"] 并补进该技能元素桶；武器与其它技能、金币、护盾一律不动
#（武器伤害不获得组合加成：U 已在牌谱层抑制 W/T）。
# 技能条件自 2026-11-30 起用 kinds 白名单 [damage, special]（19 个攻击技能）；
# 这里按「条件声明 source_kind=skill 且 kind=damage 或 kinds 含当前 kind」定位，
# 不再写死 kind=="damage"。
static func _last_stand(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var assignment: Array = ctx.get("assignment", [])
	var conds: Array = (pattern.match_rule as Dictionary).get("all", [])
	if conds.is_empty() or assignment.size() != conds.size():
		return
	var skill_card: Dictionary = {}
	for i in range(conds.size()):
		var cond: Dictionary = conds[i]
		if String(cond.get("source_kind", "")) != "skill":
			continue
		var card: Dictionary = assignment[i]
		var ck := _symbol_kind(card.get("sym"))
		var wanted := false
		if String(cond.get("kind", "")) == "damage":
			wanted = ck == "damage"
		elif cond.has("kinds"):
			var ks = cond["kinds"]
			wanted = (ks is Array) and (ks as Array).has(ck)
		if wanted:
			skill_card = card
			break
	if skill_card.is_empty():
		return
	var sid := String(skill_card.get("source", ""))
	if not sid.begins_with("skill:"):
		return
	var d := float((acc["source_dmg"] as Dictionary).get(sid, 0.0))
	if d <= 0.0:
		return
	var ratio := float(pattern.effect_params.get("damage_ratio", 0.5))
	var elem := String(skill_card.get("element", "none"))
	if elem == "":
		elem = "none"
	var bonus := d * ratio
	acc["dmg"] = float(acc["dmg"]) + bonus
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	bucket[elem] = float(bucket.get(elem, 0.0)) + bonus
	if acc.has("lines"):
		acc["lines"].append("   ⚔️ %s：%s 伤害 +%d%%（+%d）" % [
			String(pattern.name), sid, int(round(ratio * 100.0)), int(round(bonus))])


# T02 防御术式：额外护盾；敌方当前是蓄力/重击意图时给更高的值。
static func _defense_support(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var flat := float(pattern.effect_params.get("shield_flat", 8.0))
	var heavy := float(pattern.effect_params.get("shield_heavy", 12.0))
	var t := String(ctrl.enemy_intent.get("type", ""))
	var gain := heavy if (t == "heavy" or t == "charge") else flat
	acc["shield"] = float(acc["shield"]) + gain
	if acc.has("lines"):
		acc["lines"].append("   🛡 防御术式：护盾 +%d（意图 %s）" % [int(round(gain)), t if t != "" else "无"])


# T03 恢复术式：本轮治疗 +25%；HP 不高于 50% 时额外净化一个可净化减益。
# 满血时不应激活 —— 由 CombatSystem 在选牌阶段排除（见 _apply_patterns）。
static func _recovery_support(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var heal := float(acc["heal"])
	var mult := float(pattern.effect_params.get("heal_mult", 1.25))
	if heal > 0.0 and mult > 1.0:
		var bonus := heal * (mult - 1.0)
		acc["heal"] = heal + bonus
		if acc.has("lines"):
			acc["lines"].append("   ✚ 恢复术式：治疗 +%d%%（+%d）" % [
				int(round((mult - 1.0) * 100.0)), int(round(bonus))])
	# 低血线净化：走 debuff_system.purify_one（与消耗品共用同一套优先级）
	var th := float(pattern.effect_params.get("low_hp_threshold", 0.5))
	if float(ctrl.player_hp_max) > 0.0 and float(ctrl.player_hp) / float(ctrl.player_hp_max) <= th:
		var removed := ""
		if ctrl.debuffs != null:
			removed = String(ctrl.debuffs.purify_one(ctrl))
		acc["recovery_purify"] = removed != ""
		if acc.has("lines"):
			if removed != "":
				acc["lines"].append("   ✚ 恢复术式：低血线（≤%d%%），净化「%s」" % [
					int(round(th * 100.0)), ctrl.debuffs.name_of(removed)])
			else:
				acc["lines"].append("   ✚ 恢复术式：低血线（≤%d%%），但没有可净化的减益" % int(round(th * 100.0)))


# Sprint 2A：跨元素桶普通伤害转穿透（只搬桶内真实存在的份额，桶与 acc["dmg"] 同步扣减）。
static func _convert_buckets_pierce(acc: Dictionary, elems: Array, ratio: float) -> float:
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	var moved := 0.0
	for e in elems:
		var key := String(e)
		var part := float(bucket.get(key, 0.0))
		if part <= 0.0:
			continue
		var take := minf(part * ratio, part)
		bucket[key] = part - take
		acc["dmg"] = float(acc["dmg"]) - take
		moved += take
	if moved > 0.0:
		acc["pierce"] = float(acc["pierce"]) + moved
	return moved


# Sprint 2A：按元素普通伤害账追加倍率差值并同步补桶（不碰穿透/技能其它桶）。
static func _add_elem_bonus(acc: Dictionary, elems: Array, mult: float) -> float:
	if mult <= 1.0:
		return 0.0
	var bonus_sum := 0.0
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	for e in elems:
		var key := String(e)
		var part := float((acc["dmg_by_elem"] as Dictionary).get(key, 0.0))
		if part <= 0.0:
			continue
		var bonus := part * (mult - 1.0)
		acc["dmg"] = float(acc["dmg"]) + bonus
		bucket[key] = float(bucket.get(key, 0.0)) + bonus
		bonus_sum += bonus
	return bonus_sum


# W10 爆燃毒爆：当前毒伤 50% 穿透爆裂（不消层；无毒保底 12 穿透）＋燃烧 +1 层。
static func _pyro_venom_burst(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var p := pattern.effect_params as Dictionary
	var cur_poison := int(ctrl.enemy_status.get("poison", 0))
	var pierce_dmg := float(p.get("fallback_pierce", 12))
	if cur_poison > 0 and ctrl.status_system != null:
		var base := float(ctrl.status_system.status_base("poison"))
		var mult: float = ElementCounter.multiplier("poison", String(ctrl.enemy_element))
		var boost := 1.0
		if int(ctrl.deprived_level) < 1:
			boost = float(ctrl.charm_status_boost)
		var full_tick := float(cur_poison) * base * mult * boost
		pierce_dmg = full_tick * float(p.get("pierce_ratio", 0.5))
	acc["pierce"] = float(acc["pierce"]) + pierce_dmg
	_add_status(acc, "burn", int(p.get("burn_extra", 1)))
	if acc.has("lines"):
		acc["lines"].append("   🔥☠ 爆燃毒爆：当前毒 %d 层立即爆裂 %d 穿透（不消层）＋燃烧 +%d" % [
			cur_poison, int(round(pierce_dmg)), int(p.get("burn_extra", 1))])


# W11 冻蚀碎甲：立即削减敌人 15 护甲（在 _phase_attack 前生效，计入结算护甲差值）＋冰暗伤害 25% 转穿透。
static func _frost_dark_shatter(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var armor_cut := int(pattern.effect_params.get("armor_cut", 15))
	var before_armor := maxi(0, int(ctrl.enemy_armor))
	var real_cut := mini(before_armor, armor_cut)
	ctrl.enemy_armor = before_armor - real_cut
	var moved := _convert_buckets_pierce(acc, ["ice", "dark"], float(pattern.effect_params.get("pierce_ratio", 0.25)))
	if acc.has("lines"):
		acc["lines"].append("   ❄🌑 冻蚀碎甲：敌人护甲 -%d，冰暗伤害 25%% 转穿透（%d）" % [real_cut, int(round(moved))])


# W12 日月蚀：光暗伤害 30% 转穿透＋本轮光暗伤害 10% 治疗（上限 12，溢出走 on_heal_overflow）。
static func _solar_eclipse(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var p := pattern.effect_params as Dictionary
	var light_dmg := float((acc["dmg_by_elem"] as Dictionary).get("light", 0.0))
	var dark_dmg := float((acc["dmg_by_elem"] as Dictionary).get("dark", 0.0))
	var moved := _convert_buckets_pierce(acc, ["light", "dark"], float(p.get("pierce_ratio", 0.3)))
	var heal_amt := mini(int(p.get("heal_cap", 12)), int(round((light_dmg + dark_dmg) * float(p.get("heal_ratio", 0.1)))))
	var gain := 0
	var overflow := 0
	if heal_amt > 0:
		var missing := maxi(0, int(ctrl.player_hp_max) - int(ctrl.player_hp))
		gain = mini(heal_amt, missing)
		overflow = maxi(0, heal_amt - missing)
		if gain > 0:
			ctrl.player_hp = int(ctrl.player_hp) + gain
			acc["heal_gain"] = int(acc.get("heal_gain", 0)) + gain
			acc["w12_heal_gain"] = gain
			if acc.get("pending_player_pops") is Array:
				(acc["pending_player_pops"] as Array).append({"text": "✚ +%d" % gain, "color": Color(0.45, 1.0, 0.6)})
		if overflow > 0 and ctrl.charm_effects != null:
			ctrl.charm_effects.on_heal_overflow(overflow)
	if acc.has("lines"):
		acc["lines"].append("   🌗 日月蚀：光暗伤害 30%% 转穿透（%d），回复 HP %d（溢出 %d）" % [
			int(round(moved)), gain, overflow])


# W13 烈阳净灼：净化自身 1 个可净化减益＋燃烧 +2 层＋光火伤害 +15%。
static func _solar_flame_purge(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var ctrl = ctx.get("ctrl")
	if ctrl == null:
		return
	var p := pattern.effect_params as Dictionary
	var removed := ""
	if ctrl.charm_effects != null and ctrl.charm_effects.has_method("_purify_one_player_negative"):
		removed = String(ctrl.charm_effects._purify_one_player_negative())
	elif ctrl.debuffs != null:
		removed = String(ctrl.debuffs.purify_one(ctrl))
	acc["w13_purified"] = removed
	_add_status(acc, "burn", int(p.get("burn_extra", 2)))
	var bonus := _add_elem_bonus(acc, ["light", "fire"], float(p.get("damage_mult", 1.15)))
	if acc.has("lines"):
		acc["lines"].append("   🌞 烈阳净灼：净化「%s」，灼烧 +%d，光火伤害 +15%%（+%d）" % [
			removed if removed != "" else "无", int(p.get("burn_extra", 2)), int(round(bonus))])


# W14 迟滞剧毒：中毒 +2＋霜冻 +1＋毒冰伤害 +15%。
static func _venom_frost_haze(acc: Dictionary, pattern, ctx: Dictionary) -> void:
	var p := pattern.effect_params as Dictionary
	_add_status(acc, "poison", int(p.get("poison_extra", 2)))
	_add_status(acc, "frost", int(p.get("frost_extra", 1)))
	var bonus := _add_elem_bonus(acc, ["poison", "ice"], float(p.get("damage_mult", 1.15)))
	if acc.has("lines"):
		acc["lines"].append("   ☠❄ 迟滞剧毒：中毒 +%d、霜冻 +%d，毒冰伤害 +15%%（+%d）" % [
			int(p.get("poison_extra", 2)), int(p.get("frost_extra", 1)), int(round(bonus))])


# 牌谱新增的状态层：写入独立字段，由 CombatSystem 在牌谱结算后统一落地。
# 不能直接写 acc["status_stacks"]——那一份在 _phase_defense 已经落地过了，
# 牌谱阶段再改它不会进入 enemy_status（Step 2 曾因此静默失效）。
static func _add_status(acc: Dictionary, status: String, n: int) -> void:
	if n <= 0:
		return
	if not acc.has("pattern_status"):
		acc["pattern_status"] = {}
	var ps: Dictionary = acc["pattern_status"]
	ps[status] = int(ps.get(status, 0)) + n
