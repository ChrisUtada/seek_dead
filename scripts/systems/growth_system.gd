# GrowthSystem — 角色历练与技艺（M2-01 建立，G7-A S1 扩至三幕）
# 运行时经 duel_controller preload 实例化（不注册全局 class_name——headless 测试环境不刷新类缓存）。
# 职责：技艺三选一（概率注入战后奖励池）+ 幕间锻魂。2026-11-19 移除等级/经验/升级。
# 技艺效果在各自落点读取本系统的查询接口（守势 / 精打细算 / 落点吸附 / 宽判窗口 / 废铁豁免），
# 只有「坚韧」「备用药剂」「回春」「积蓄」在落点即时结算。整局状态经 reset_run 清零（新一局 / 战败回整备）。
# 规格见 docs/移除玩家等级_替代方案_2026-11-19.md（等级已移除，技艺改概率注入三选一）；
# 随机技艺池 8；旧技艺「精打细算」仅作存档兼容，不再进入随机候选。

var _ctrl  # DuelController

const FAMILIES := {"survive": "生存", "plan": "运筹"}
# P0-2（2026-11-03）：给每个家族一句「打法方向」，选择前能预判自己走哪条线。
const FAMILY_HINT := {"survive": "更耐打", "plan": "更多资源", "aim": "更易停中"}
const FAMILY_ORDER := ["survive", "plan", "aim"]
const PERKS := [
	# B4（2026-11-30）：purpose 按技艺真实效果标注，供奖励生成侧直接填 purposes，不另查表。
	{"id": "tough", "family": "survive", "purpose": "survival", "name": "坚韧", "desc": "最大 HP +10，并立即恢复 10 HP"},
	{"id": "guard", "family": "survive", "purpose": "survival", "name": "守势", "desc": "每房开局获得 8 护盾"},
	{"id": "reserve", "family": "plan", "purpose": "build", "name": "备用药剂", "desc": "获得时，腰带上所有消耗品各 +1 次使用次数"},
	# G7-A S1（2026-11-08 拍板）：每家族 +1，池 6→9，支撑 Lv.6 的第三次选择。
	{"id": "regen", "family": "survive", "purpose": "survival", "name": "回春", "desc": "每次房间胜利恢复 4 HP（BOSS 房 8 HP）"},
	{"id": "hoard", "family": "plan", "purpose": "economy", "name": "积蓄", "desc": "每次房间胜利获得 2 金（BOSS 房 5 金）"},
	# 2026-11-19 P1.1③：原 3 项目押技艺（snap/wide/mercy）迁出至 reel_control 类别，消除双入口。
	# 补 3 项生存/运筹型，池深保持 8（roll_choices 需 ≥3 未拥有候选，5 项会后期抽干）。
	{"id": "surge", "family": "survive", "purpose": "survival", "name": "蓄能", "desc": "每房开局额外获得 5 点护盾"},
	{"id": "reclaim", "family": "plan", "purpose": "economy", "name": "回收", "desc": "每次房间胜利额外获得 2 金币"},
	{"id": "spare", "family": "plan", "purpose": "economy", "name": "余裕", "desc": "满血时每次房间胜利额外获得 3 金币"},
]
# 回春 / 积蓄的数值（只在这里改，测试与文档都引用这两组常量）。
const REGEN_HP := 4
const REGEN_HP_BOSS := 8
const HOARD_GOLD := 2
const HOARD_GOLD_BOSS := 5
# 操控能力唯一由 reel_control 奖励授予（技艺侧已迁出）。
const MERCY_PER_TURN := 1       # 废铁转化：每回合最多触发次数（废铁→+金）
# 落点吸附已移除（盲目前后N格是干扰、无正面收益）；改为每房1次废铁改判 trash_reroll（在 ReadabilitySystem）
# 宽判窗口已移除，改为缓速操控 slow_ramp（在 ReelSystem._accel() 读 reel_controls）
# 2026-11-19 P1.1③ 新增三项生存/运筹型技艺（补 aim 空位，池深保持 8）。
const SURGE_SHIELD := 5         # 蓄能：每房开局额外护盾
const RECLAIM_GOLD := 2         # 回收：每房胜利额外金币
const SPARE_GOLD := 3           # 余裕：满血时每房胜利额外金币
const GUARD_SHIELD := 8
# 幕间锻魂——进入 ACT II / ACT III 时由玩家二选一（体验单 2026-12-10）。
# 淬锋：本局所有符号伤害 +8（与 T1.7 收口值一致，保持 W17/A2 可比）。
# 磐岩：最大生命 +15 并回复 15（不超上限；与事件交易 maxhp 同一结算路径）。
# 只改本局运行时状态，不改敌人 / ante / 存档；ACT I 不发也不显示。
const ACT_BOON_POWER := 8
const ACT_BOON_HP := 15
const ACT_BOON_HP_HEAL := 25          # Sprint 7A：磐岩回复量 15 → 25（最大生命仍 +15）
const ACT_BOON_TUNING_DISCOUNT := 2  # Sprint 7A：调律每次使战后重抽基础费 -2（下限 3）
const BOON_KINDS := ["power", "hp", "tuning"]   # 淬锋 / 磐岩 / 调律

var enabled: bool = true         # 探针开关（M2-04 对照组）：false 时房间胜利不发历练
var perk_ids: Array[String] = []
# S4-1：仅本局有效的幕间锻魂幂等账本。以 act 号为键，同幕重复调用直接返回；
# 不入局外存档，新一局由 reset_run() 清空。Journal 不另建账本，以本集合为唯一守卫。
var granted_acts: Dictionary = {}
# 体验单（2026-12-10）：本局每幕的锻魂选择，act -> "power"/"hp"。
# 与 granted_acts 同一生命周期；ESC 本局概览与章节头「已获得」只读态都读它。
var boon_choices: Dictionary = {}
# 体验单（2026-12-10）B 组：技艺三张候选在「生成时」冻结（id 与展示顺序），随局内存档入档。
# 读档只按 id 放回，不再调用 roll_choices；选中 / 离开该屏 / 新局时清空，重入同一屏不重抽。
var pending_perk_choices: Array[String] = []
# 体验单（2026-12-11）A 组：最终展示的那一张也冻结（id），读档直接还原，不再用全局 randi 重挑。
var pending_perk_pick: String = ""
# A2：重抽 = 新一次生成。记下上一批 id，下一次 roll 时排除，保证「换一批」而不是只换 pick。
var _perk_reroll_exclude: Array[String] = []



func _init(ctrl) -> void:
	_ctrl = ctrl


# 新一局 / 战败回整备：历练与技艺清零（最大 HP 由 LoadoutSystem.reset_run_state 回基础值）。
func reset_run() -> void:
	perk_ids.clear()
	granted_acts.clear()   # S4-1：新一局清空，按新生命周期可重新发放
	boon_choices.clear()   # 体验单（2026-12-10）：锻魂选择随本局重置
	pending_perk_choices.clear()   # B 组：冻结的候选不跨局
	pending_perk_pick = ""         # A 组：冻结的最终选择不跨局
	_perk_reroll_exclude.clear()


func has_perk(id: String) -> bool:
	return perk_ids.has(id)


# P0-2：本局技艺的方向摘要（按固定顺序聚合家族），供 HUD tooltip / 成长结算页头展示。
func summary_line() -> String:
	if perk_ids.is_empty():
		return "技艺：无"
	var counts := {}
	for pid in perk_ids:
		var fam := _family_of(pid)
		if fam != "":
			counts[fam] = int(counts.get(fam, 0)) + 1
	var parts: Array[String] = []
	for fid in FAMILY_ORDER:
		var n: int = int(counts.get(fid, 0))
		if n > 0:
			parts.append("%s×%d" % [FAMILIES[fid], n])
	return "技艺 " + "·".join(parts)


# P0-2：完整明细（tooltip 用）：每项技艺带家族与效果。
func detail_text() -> String:
	if perk_ids.is_empty():
		return "技艺：无"
	var lines: Array[String] = ["技艺："]
	for pid in perk_ids:
		lines.append("· %s（%s）%s" % [perk_name(pid), perk_family(pid), perk_desc(pid)])
	return "\n".join(lines)


# G7-A S1（2026-11-08 拍板）：房间胜利后的技艺结算（回春 / 积蓄）。
# 与 reward_system.note_skill_pity_room 同一处调用（room_flow._settle_victory），只读本局状态；
# 不发经验、不改房间数值、不碰掉落与 RNG。
func apply_victory_perks(kind: String) -> void:
	if not enabled:
		return
	var is_boss: bool = kind == "boss"
	if has_perk("regen"):
		var amount: int = REGEN_HP_BOSS if is_boss else REGEN_HP
		var before: int = _ctrl.player_hp
		_ctrl.player_hp = mini(_ctrl.player_hp_max, before + amount)
		var healed: int = _ctrl.player_hp - before
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_heal(healed, 0, "regen")   # T1.8 分来源观测
		if healed > 0 and _ctrl.hud != null:
			_ctrl.hud._log("🌿 回春：HP %d/%d → %d/%d（+%d）" % [
				before, _ctrl.player_hp_max, _ctrl.player_hp, _ctrl.player_hp_max, healed])
			_ctrl.hud._popup("❤+%d" % healed, Palette.POP_HEAL, _ctrl.hud._player_sprite_anchor())
		_ctrl.invalidate_state()
		# T0-4：真实治疗入口必须主动刷新 HUD（标签/血条），否则 invalidate_state 只失效缓存不重绘。
		# _refresh_meta 内部已含 invalidate_state，并让 _refresh_vitals 按真实 HP 处理影子遮蔽。
		if _ctrl.hud != null:
			_ctrl.hud._refresh_meta()
	if has_perk("hoard"):
		var gold: int = HOARD_GOLD_BOSS if is_boss else HOARD_GOLD
		_ctrl.gold += gold
		if _ctrl.hud != null:
			_ctrl.hud._log("📦 积蓄：金币 +%d（共 %d）" % [gold, _ctrl.gold])
			_ctrl.hud._popup("💰+%d" % gold, Palette.POP_GOLD, _ctrl.hud._player_sprite_anchor())
			_ctrl.hud._refresh_meta()
		_ctrl.invalidate_state()
	# P1.1③：回收（每房+金）/ 余裕（满血时每房+金）
	if has_perk("reclaim"):
		_ctrl.gold += RECLAIM_GOLD
		if _ctrl.hud != null:
			_ctrl.hud._log("♻️ 回收：金币 +%d（共 %d）" % [RECLAIM_GOLD, _ctrl.gold])
		_ctrl.invalidate_state()
	if has_perk("spare") and int(_ctrl.player_hp) >= int(_ctrl.player_hp_max):
		_ctrl.gold += SPARE_GOLD
		if _ctrl.hud != null:
			_ctrl.hud._log("🎒 余裕（满血）：金币 +%d（共 %d）" % [SPARE_GOLD, _ctrl.gold])
		_ctrl.invalidate_state()


# 体验单（2026-12-10）：章节头用的幕间锻魂数据。
# power/hp 是两档数值；total 是「若本次选淬锋」的累计（ACT2=8、ACT3=16，含本次）；
# granted/choice 供「已获得」只读态使用。act < 2 返回空字典——ACT1 不发也不显示。
func act_boon_preview(act: int) -> Dictionary:
	if not enabled or act < 2:
		return {}
	return {
		"power": ACT_BOON_POWER,
		"hp": ACT_BOON_HP,
		"heal": ACT_BOON_HP_HEAL,
		"tuning_discount": ACT_BOON_TUNING_DISCOUNT,
		"total": ACT_BOON_POWER * (_choice_count("power") + (0 if granted_acts.has(act) else 1)),
		"hp_total": ACT_BOON_HP * (_choice_count("hp") + (0 if granted_acts.has(act) else 1)),
		"granted": granted_acts.has(act),
		"choice": String(boon_choices.get(act, "")),
	}


# Sprint 7A：调律常驻祝福——战后付费重抽基础费减免（保底 3 金由 base_paid_reroll_cost 钳制）
# 与每房/幕间商店免费刷新次数。两者均由 boon_choices 中的 tuning 次数唯一派生，
# reset_run 清空 choices 即归零，读档经 boon_choices 还原自动精确恢复（老档无 tuning 恒为 0）。
func boon_reroll_discount() -> int:
	return ACT_BOON_TUNING_DISCOUNT * _choice_count("tuning")


func boon_shop_free_rerolls() -> int:
	return _choice_count("tuning")


func serialize() -> Dictionary:
	var granted: Array = []
	for a in granted_acts:
		granted.append(int(a))
	granted.sort()
	var choices := {}
	for a in boon_choices:
		choices[str(int(a))] = String(boon_choices[a])
	return {"choices": choices, "granted": granted, "tuning": boon_shop_free_rerolls()}


func deserialize(d: Dictionary) -> void:
	granted_acts.clear()
	boon_choices.clear()
	var granted = d.get("granted", [])
	if granted is Array:
		for a in granted:
			granted_acts[int(a)] = true
	var choices = d.get("choices", {})
	if choices is Dictionary:
		for k in choices:
			boon_choices[int(k)] = String(choices[k])


# 体验单（2026-12-10）：本局已选择某一路线的幕数。
func _choice_count(kind: String) -> int:
	var n := 0
	for a in boon_choices:
		if String(boon_choices[a]) == kind:
			n += 1
	return n


# 体验单（2026-12-09）：本局锻魂的「伤害累计」（只读）。ESC 概览页用它把
# run_power_bonus 拆成「锻魂 / 研磨」两行，不新增统计字段。
func boon_total() -> int:
	return ACT_BOON_POWER * _choice_count("power")


# 体验单（2026-12-10）：本局磐岩带来的最大生命累计（只读，供 ESC 概览）。
func boon_hp_total() -> int:
	return ACT_BOON_HP * _choice_count("hp")


# 体验单（2026-12-10）：关闭章节头后的非模态横幅文案。kind 取本幕记录。
func act_boon_banner_text(act: int) -> String:
	match String(boon_choices.get(act, "")):
		"power":
			return "⚔ 淬锋：本局符号伤害 +%d（累计 +%d）" % [ACT_BOON_POWER, boon_total()]
		"hp":
			return "🛡 磐岩：最大生命 +%d（累计 +%d）" % [ACT_BOON_HP, boon_hp_total()]
		"tuning":
			return "⚙ 调律：战后重抽 -%d 金 / 商店免费刷 +%d" % [boon_reroll_discount(), boon_shop_free_rerolls()]
	return ""


# G7-A S5 后续（2026-11-09）：幕间锻魂。线性换幕由 DuelController 在进入下一幕
# 首个房间前按玩家的选择调用一次；仅 act >= 2 生效，因此 ACT I 开局与单幕局行为不变。
# 体验单（2026-12-10）：kind = "power"（淬锋，默认，兼容旧调用）/ "hp"（磐岩）。
# 复用 reward_system.run_power_bonus（与「攻击研磨」同一本局加成层），HP 走最大生命同池。
# 返回 true 表示本次真正发放；已发过 / 参数非法返回 false（幂等且无副作用）。
func grant_act_boon(act: int, kind: String = "power") -> bool:
	if not enabled or act < 2 or not BOON_KINDS.has(kind):
		return false
	# S4-1：同幕幂等守卫——已发过直接返回，不重复加数值、不重复记 Journal。
	if granted_acts.has(act):
		return false
	granted_acts[act] = true
	boon_choices[act] = kind
	var amount := 0
	if kind == "power":
		amount = ACT_BOON_POWER
		_ctrl._reward_system.run_power_bonus += ACT_BOON_POWER
		if _ctrl.hud != null:
			# 体验单（2026-12-09）：日志改人话；弹窗不挂血条（血条上的 +8 会被误读为回血）。
			# 换幕提示由章节头承担（ChapterIntro），这里只留战斗内日志一行。
			_ctrl.hud._log("◆ 幕间锻魂·淬锋：本局所有符号伤害 +%d（累计 +%d）" % [
				ACT_BOON_POWER, _ctrl._reward_system.run_power_bonus])
	elif kind == "hp":
		amount = ACT_BOON_HP
		var hp_before: int = int(_ctrl.player_hp)
		_ctrl.player_hp_max += ACT_BOON_HP
		_ctrl.player_hp = mini(_ctrl.player_hp_max, _ctrl.player_hp + ACT_BOON_HP_HEAL)
		var healed_now: int = int(_ctrl.player_hp) - hp_before
		if _ctrl.hud != null:
			_ctrl.hud._log("◆ 幕间锻魂·磐岩：最大生命 +%d，回复 +%d（现 %d/%d）" % [
				ACT_BOON_HP, healed_now, _ctrl.player_hp, _ctrl.player_hp_max])
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_heal(healed_now, 0, "regen")   # T1.8 观测：如实记真实回复量
	else:
		# tuning（调律）：重抽基础费 -2、免费刷新 +1（计数由 boon_choices 派生，此处仅日志与刷新）
		amount = 1
		if _ctrl._reward_system != null and _ctrl._reward_system._draft_composer != null:
			_ctrl._reward_system._draft_composer.paid_reroll_base_discount = boon_reroll_discount()
			_ctrl._reward_system._draft_composer.paid_reroll_cost = (
				_ctrl._reward_system._draft_composer.base_paid_reroll_cost()
				+ 5 * _ctrl._reward_system._draft_composer.paid_rerolls_used)
		if _ctrl.hud != null:
			_ctrl.hud._log("◆ 幕间锻魂·调律：战后付费重抽基础费 -%d（当前 -%d），商店免费刷新 +1" % [
				ACT_BOON_TUNING_DISCOUNT, boon_reroll_discount()])
		# 幕间圣所旁边的商店若开着，立即刷新按钮显示 0 金免费刷新
		if _ctrl.hud != null and _ctrl.hud.has_method("shop_screen_is_open") and _ctrl.hud.shop_screen_is_open():
			_ctrl.hud._refresh_shop()
	if _ctrl._journal != null:
		_ctrl._journal.note_act_boon(act, kind, amount)
	_ctrl.invalidate_state()
	# HUD 刷新入口保留（T0-4）：磐岩改 HP，淬锋改伤害；两者都主动重绘标签/血条，
	# 确保受击影子期不遮蔽真实 HP——「刷新不得因收口而失效」。
	if _ctrl.hud != null:
		_ctrl.hud._refresh_meta()
	return true


# 三选一候选：按家族打乱后各取一个未拥有技艺（候选覆盖不同家族，不出现同义卡）。
# 展示即定完整效果——效果为常量，选择后不再随机。
# B 组：一次 roll 的结果即冻结（id 与顺序）；重复调用返回同一组，不重抽。
# 只有选中 / 离开该屏 / 新局（clear_pending_perk_choices）或显式重抽（reroll_perk_choices）后才重新生成。
# A2：重抽 = 新一次生成——上一批 id 记在 _perk_reroll_exclude，本函数一次性消费，
#     尽量换掉整批（而不是只换最终展示的那张）。
func roll_choices() -> Array:
	var frozen := _frozen_choice_views()
	if not frozen.is_empty():
		return frozen
	var exclude: Array[String] = _perk_reroll_exclude.duplicate()
	_perk_reroll_exclude.clear()
	var families: Array = FAMILIES.keys()
	families.shuffle()
	var picks: Array = []
	for fam in families:
		if picks.size() >= 3:
			break
		var cands := _pickable(_unowned_in(fam), exclude)
		if cands.is_empty():
			continue
		cands.shuffle()
		picks.append(cands[0])
	if picks.size() < 3:   # 家族不足时从剩余未拥有技艺补齐
		var rest := _pickable(_unowned_in(""), exclude)
		rest.shuffle()
		for p in rest:
			if picks.size() >= 3:
				break
			if not picks.has(p):
				picks.append(p)
	# 重抽后池中已无未展示过的技艺：退回完整未拥有池，并给出明确提示（不静默返回同一组）。
	if picks.is_empty() and not exclude.is_empty():
		Debug.warn("GrowthSystem: 重抽后已无可换的新技艺，退回完整未拥有池")
		var all := _unowned_in("")
		all.shuffle()
		for p in all:
			if picks.size() >= 3:
				break
			picks.append(p)
	var views: Array = picks.map(func(p): return _choice_view(p))
	pending_perk_choices.clear()
	for v in views:
		pending_perk_choices.append(String(v["id"]))
	pending_perk_pick = ""   # A1：新一批候选，最终选择待重新冻结
	return views


# A2：重抽入口——把当前这批 id 记为排除项，清掉冻结的候选与最终选择，再重新生成。
# 多次重抽时排除项累积（每次 roll 一次性消费，之后再重抽会记下新一批）。
func reroll_perk_choices() -> Array:
	for pid in pending_perk_choices:
		if not _perk_reroll_exclude.has(pid):
			_perk_reroll_exclude.append(pid)
	pending_perk_choices.clear()
	pending_perk_pick = ""
	return roll_choices()


# A1：最终展示的那一张——首次调用时冻结到 pending_perk_pick，之后（含读档）按 id 还原，
# 不再用全局 randi() 重挑。返回展示视图（与 _choice_view 同构），无候选时返回 {}。
func pick_frozen_perk(choices: Array = []) -> Dictionary:
	var views: Array = choices if not choices.is_empty() else roll_choices()
	if views.is_empty():
		return {}
	if pending_perk_pick != "":
		for v in views:
			if String(v.get("id", "")) == pending_perk_pick:
				return v
	var picked: Dictionary = views[randi() % views.size()]
	pending_perk_pick = String(picked.get("id", ""))
	return picked


# A1：读档恢复最终选择——只接受仍在冻结候选内、且未拥有的 id。
func restore_pending_perk_pick(raw) -> void:
	var pid := String(raw) if raw != null else ""
	if pid == "":
		return
	if perk_ids.has(pid) or _perk_by_id(pid).is_empty():
		return
	if not pending_perk_choices.is_empty() and not pending_perk_choices.has(pid):
		return
	pending_perk_pick = pid


func _pickable(cands: Array, exclude: Array[String]) -> Array:
	if exclude.is_empty():
		return cands
	var out: Array = []
	for p in cands:
		if not exclude.has(String(p["id"])):
			out.append(p)
	return out


# B 组：按冻结 id（原顺序）还原展示视图；已拥有/未知 id 跳过。
# 冻结集为空（或全部失效）返回 []，调用方据此重新生成。
func _frozen_choice_views() -> Array:
	var out: Array = []
	for pid in pending_perk_choices:
		if perk_ids.has(String(pid)):
			continue
		var p := _perk_by_id(String(pid))
		if p.is_empty():
			continue
		out.append(_choice_view(p))
	if out.is_empty() and not pending_perk_choices.is_empty():
		pending_perk_choices.clear()
	return out


# B 组：清空冻结候选（选中 / 离开界面 / 新局）。A1：最终选择一并清空。
func clear_pending_perk_choices() -> void:
	pending_perk_choices.clear()
	pending_perk_pick = ""


# B 组：读档恢复——按 id 原顺序放回，只保留合法且未拥有的项（不调用 roll_choices）。
func restore_pending_perk_choices(raw) -> void:
	pending_perk_choices.clear()
	pending_perk_pick = ""
	if not (raw is Array):
		return
	var seen := {}
	for v in raw:
		var pid := String(v)
		if seen.has(pid) or perk_ids.has(pid) or _perk_by_id(pid).is_empty():
			continue
		seen[pid] = true
		pending_perk_choices.append(pid)


func _perk_by_id(id: String) -> Dictionary:
	for p in PERKS:
		if String(p["id"]) == id:
			return p
	return {}


# 候选展示口径：描述 + 展示时的当前→升级后数值（确认前预览）。
# P0-2：每张卡都带「方向」与可量化前后值，玩家不必靠猜测判断强弱。
func _choice_view(p: Dictionary) -> Dictionary:
	var desc: String = p["desc"]
	match String(p["id"]):
		"tough":
			var hp: int = _ctrl.player_hp_max
			desc += "（最大 HP %d → %d，立即回 10）" % [hp, hp + 10]
		"guard":
			var shield_now: int = int(_ctrl.charm_room_shield) + int(_ctrl._reward_system.run_shield_next)
			desc += "（每房开局护盾 %d → %d）" % [shield_now, shield_now + GUARD_SHIELD]
		"reserve":
			var charges_now := 0
			for slot in _ctrl.consumable_slots:
				charges_now += int(slot["charges"])
			var slot_n: int = _ctrl.consumable_slots.size()
			desc += "（腰带 %d 格合计次数 %d → %d）" % [slot_n, charges_now, charges_now + slot_n]
		"surge":
			desc += "（每房开局护盾 +%d）" % SURGE_SHIELD
		"reclaim":
			desc += "（每房胜利金币 +%d）" % RECLAIM_GOLD
		"spare":
			desc += "（满血时每房胜利金币 +%d）" % SPARE_GOLD
		"regen":
			desc += "（房胜利 HP +%d → BOSS 房 +%d）" % [REGEN_HP, REGEN_HP_BOSS]
		"hoard":
			desc += "（房胜利 金 +%d → BOSS 房 +%d）" % [HOARD_GOLD, HOARD_GOLD_BOSS]
	return {"id": p["id"], "family": FAMILIES[p["family"]], "purpose": String(p.get("purpose", "")),
		"hint": String(FAMILY_HINT.get(p["family"], "")), "name": p["name"], "desc": desc}


func _family_of(id: String) -> String:
	for p in PERKS:
		if p["id"] == id:
			return String(p["family"])
	return ""


func _unowned_in(family: String) -> Array:
	var out: Array = []
	for p in PERKS:
		if family != "" and p["family"] != family:
			continue
		if perk_ids.has(p["id"]):
			continue
		out.append(p)
	return out


# 战利品直接授予一项未拥有技艺。
func grant_perk(id: String) -> bool:
	if perk_ids.has(id) or perk_name(id) == "":
		return false
	return pick(id)


# 选定技艺：瞬时效果在此结算。非法选择返回 false。
# 2026-11-19：技艺改由三选一常驻/概率注入，选中即授予，不再需要 pending_picks 门控。
func pick(id: String) -> bool:
	if perk_ids.has(id) or perk_name(id) == "":
		return false
	perk_ids.append(id)
	clear_pending_perk_choices()   # B 组：选定即清空冻结候选
	match id:
		"tough":
			var hp_before_tough: int = _ctrl.player_hp
			_ctrl.player_hp_max += 10
			_ctrl.player_hp = mini(_ctrl.player_hp_max, _ctrl.player_hp + 10)
			if _ctrl._telemetry != null:
				_ctrl._telemetry.on_heal(_ctrl.player_hp - hp_before_tough, 0, "regen")   # T1.8 观测
		"reserve":
			for slot in _ctrl.consumable_slots:
				slot["charges"] += 1
	if _ctrl._journal != null:
		_ctrl._journal.note_growth(id, perk_name(id))   # G5 工具：自动记录成长选择
	_ctrl.hud._log("✦ 习得技艺「%s」：%s" % [perk_name(id), perk_desc(id)])
	# T0-4：坚韧改了最大 HP/当前 HP，必须让 BattleState 快照失效并主动重绘 HUD。
	# 只对改 HP 的瞬时技艺刷新，避免影响「备用药剂」等不改血条的技艺路径。
	if id == "tough":
		_ctrl.invalidate_state()
		if _ctrl.hud != null:
			_ctrl.hud._refresh_meta()
	return true


func perk_name(id: String) -> String:
	for p in PERKS:
		if p["id"] == id:
			return p["name"]
	return ""


func perk_desc(id: String) -> String:
	for p in PERKS:
		if p["id"] == id:
			return p["desc"]
	return ""


func perk_family(id: String) -> String:
	for p in PERKS:
		if p["id"] == id:
			return FAMILIES[p["family"]]
	return ""


# —— 落点查询（守势 / 蓄能 / 操控）——

# 守势 + 蓄能：每房开局护盾（RoomFlow / _start_room 叠加到 player_shield）
func room_shield() -> int:
	var shield: int = 0
	if has_perk("guard"):
		shield += GUARD_SHIELD
	if has_perk("surge"):
		shield += SURGE_SHIELD
	return shield


# P1.1③：操控能力唯一由 reel_control 奖励授予（技艺侧已迁出，消除双入口）。
func _has_control(id: String) -> bool:
	return _ctrl != null and _ctrl.reel_controls.has(id)


# 废铁转化：每回合可用次数（0 = 未拥有）
func mercy_per_turn() -> int:
	return MERCY_PER_TURN if _has_control("mercy") else 0
