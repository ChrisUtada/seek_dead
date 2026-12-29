# WeaponMastery — 武器熟练 R1–R4 与铭印（M2-02 样板；M4-01 起覆盖全部武器）
# 运行时经 duel_controller preload 实例化（不注册全局 class_name——headless 测试环境不刷新类缓存）。
# 职责：房间胜利时按「本房有效符号结算」给已装备武器累计熟练 → R2 / R3 各欠一次铭印选择 →
# 铭印写入本局运行时状态（锋铸 +基础攻击 / 调律 +符号权重 / 校准 +命中 / 暴虐 +暴击倍率），
# 不改共享 .tres。
# 规格见 docs/M0-02_样板范围.md §2；R4 一期只保留等级与外观。
# M4-01：不再限定 4 把样板武器——ACT1 白名单内全部武器（正式版即全部武器）走同一规则；
#         具体可用面由 DemoConfig 白名单收窄，成长规则本身不分叉。
# G7-A S2（2026-11-08）：候选按武器原型给（见 ARCHETYPE_CHOICES），新增校准 / 暴虐。

var _ctrl  # DuelController

const ROOM_GAIN_CAP := 3                                  # 每把每房熟练上限
const R_THRESHOLDS := {2: 3, 3: 7, 4: 12}                 # R 等级累计熟练门槛
const IMPRINT_LEVELS := [2]                               # Sprint 2B：只有 R2 欠普通精锻；R3 改欠觉醒二选一
const IMPRINT_MAX := 2
const FORGE_PCT := 0.25
const FORGE_MIN_BONUS := 4
const TUNE_STEP := 2                                      # 调律：目标主符号权重 +2
const HIT_STEP := 0.08                                    # 校准：每次 +8% 命中
const CRIT_STEP := 0.50                                   # 暴虐：每次 +0.50 三连暴倍
const HIT_NEAR_CAP := 0.95                                # 命中率高于此值时不再提供校准（+5% 会被 100% 上限吞掉）
const CATCHUP_STEP := 1                                   # G2-01：换装后每房追赶 +1 基础熟练

# 四原型默认候选组合（docs/角色与武器成长_整体方案.md §5.4）：
# LIGHT 调律/校准 · MEDIUM 锋铸/调律 · HEAVY 锋铸/暴虐 · MAGIC 调律/锋铸。
# 键为 WeaponData.Archetype 的整数值（0=LIGHT 1=MEDIUM 2=HEAVY 3=MAGIC）。
const ARCHETYPE_CHOICES := {
	0: ["tune", "calibrate"],
	1: ["forge", "tune"],
	2: ["forge", "tyrant"],
	3: ["tune", "forge"],
}
const IMPRINT_NAMES := {"forge": "锋铸", "tune": "调律", "calibrate": "校准", "tyrant": "暴虐"}

var mastery: Dictionary = {}          # 武器路径 -> 熟练累计
var imprints: Dictionary = {}         # 武器路径 -> {"forge": n, "tune": {符号路径: n}}
var owed: Array[String] = []          # 欠 R2 精锻选择的武器路径（每项 = 一次选择）
var owed_awaken: Array[String] = []   # Sprint 2B：欠 R3 觉醒二选一的武器路径
var _floor_r2_checked: Dictionary = {} # 已通过 ensure_act_floor 评估过入槽 R2 欠选的武器（随 reset_run 清零）
var banner_events: Array[String] = [] # 本局跨级/神铸横幅文案队列（测试与回放只读）
var enabled: bool = true              # 探针开关（M2-04 对照组）：false 时不累计熟练、不欠铭印
var _room_gain: Dictionary = {}       # 本房各武器已获熟练（每房上限用）
var _settled: Dictionary = {}         # 本房产生过有效结算的符号路径
var _start_paths: Dictionary = {}     # 开局已装备的武器（G2-01：只有局中新换上的武器才追赶）


func _init(ctrl) -> void:
	_ctrl = ctrl


# 新一局 / 战败回整备：熟练、铭印、欠选全部清零；同时记下开局配装。
func reset_run() -> void:
	mastery.clear()
	imprints.clear()
	owed.clear()
	owed_awaken.clear()
	_floor_r2_checked.clear()
	banner_events.clear()
	_start_paths.clear()
	for p in _ctrl.selected_loadout:
		_start_paths[String(p)] = true
	reset_room()


# 每房开局：清本房结算记录与熟练上限计数。
func reset_room() -> void:
	_room_gain.clear()
	_settled.clear()


# combat evaluate 的有效结算点调用。共享符号按来源武器分别记录，旧探针可不传来源。
func note_settle(sym_path: String, source_id: String = "") -> void:
	_settled[sym_path if source_id == "" else source_id + "|" + sym_path] = true


# R 等级：1 起步，按累计熟练跨过 R2 / R3 / R4 门槛。
func r_level(path: String) -> int:
	var m: int = int(mastery.get(path, 0))
	var lv := 1
	for k in R_THRESHOLDS:
		if m >= int(R_THRESHOLDS[k]):
			lv = maxi(lv, int(k))
	return lv


# 房间胜利：已装备且本房有有效结算的武器获得熟练；跨过 R2 / R3 则欠一次铭印。
# G2-01 追赶：本局换上的武器落后于其它已装备过的武器时，每房额外 +1 基础熟练，
# 直到追平「本局其他武器达到过的最高熟练」；仍受每房上限约束，不补发已错过的铭印。
func settle_room(kind: String) -> void:
	if not enabled:
		return
	var gain_base := 1 + (1 if kind == "elite" else 0) + (1 if kind == "boss" else 0)
	for path in _ctrl.selected_loadout:
		# T3 阶段 1：归档武器不新增熟练成长；已有熟练仅展示，不回收。
		if _is_archived(path):
			continue
		if not _weapon_settled(path):
			continue
		var room_so_far: int = int(_room_gain.get(path, 0))
		var gain := mini(gain_base, ROOM_GAIN_CAP - room_so_far)
		if gain <= 0:
			continue
		var peak := catchup_target(path)
		var catchup := 0
		if int(mastery.get(path, 0)) + gain < peak:
			catchup = mini(CATCHUP_STEP, ROOM_GAIN_CAP - room_so_far - gain)
		_room_gain[path] = room_so_far + gain + catchup
		var before: int = r_level(path)
		mastery[path] = int(mastery.get(path, 0)) + gain + catchup
		var after: int = r_level(path)
		_ctrl.hud._log("⚒ 熟练 %s +%d（R%d · %d/%d）" % [display_name(path), gain + catchup, after, int(mastery[path]), _next_threshold(after)])
		if catchup > 0:
			_ctrl.hud._log("⚒ 追赶 %s +%d：对齐本局最高熟练 %d" % [display_name(path), catchup, peak])
		_track_rank_changes(path, before, after)


# Step 6：重复武器转化为该武器熟练（战利品结算专用入口）。
# 只由 RewardSystem.settle_loot_offer 调用一次（幂等由上层保证）；不写 meta / 不改共享资源。
# 跨过 R2 / R3 时与房间结算走同一欠选通道，不额外发放技艺或铭印候选。
func grant_points(path: String, amount: int, label: String = "重复转化") -> int:
	if not enabled or amount <= 0 or path == "":
		return 0
	if not (load(path) is WeaponData):
		return 0
	# T3 阶段 1：归档武器不新增熟练成长。
	if _is_archived(path):
		return 0
	# A5（2026-11-30）：满 R4 后重复武器转熟练截断为 0，不再累加隐藏点数。
	if r_level(path) >= 4:
		return 0
	var before: int = r_level(path)
	mastery[path] = int(mastery.get(path, 0)) + amount
	var after: int = r_level(path)
	if _ctrl.hud != null:
		_ctrl.hud._log("⚒ %s：%s 熟练 +%d（R%d · %d/%d）" % [
			label, display_name(path), amount, after, int(mastery[path]), _next_threshold(after)])
	_track_rank_changes(path, before, after)
	return amount


# G2-01：追赶目标 = 本局其他武器达到过的最高基础熟练；开局配装或没有其它武器时为 0。
# 只读，用于结算与替换预览共用同一口径。
func catchup_target(path: String) -> int:
	if _start_paths.has(path):
		return 0
	var peak := 0
	for p in mastery:
		if String(p) == path:
			continue
		peak = maxi(peak, int(mastery[p]))
	return peak


# 欠铭印的候选：按武器原型给出 2 个组合（ARCHETYPE_CHOICES），只保留仍有效的项；
# 展示即定。调律仅在真实改变格数时出现，校准在接近命中上限时消失，暴虐对无暴击字段的武器不出现。
func imprint_choices(path: String) -> Array:
	var out := []
	var wd: WeaponData = load(path)
	if wd == null:
		return out
	for id in _archetype_choices(wd):
		var c := _choice_for(path, wd, String(id))
		if not c.is_empty():
			out.append(c)
	return out


# 武器原型对应的候选组合；未知/未设置（默认 MEDIUM）回落到锋铸/调律。
func _archetype_choices(wd: WeaponData) -> Array:
	return ARCHETYPE_CHOICES.get(int(wd.archetype), ARCHETYPE_CHOICES[1])


# 单项候选；不合法或会产生死升级时返回空字典。
func _choice_for(path: String, wd: WeaponData, id: String) -> Dictionary:
	match id:
		"forge":
			if not _can_general(path, "forge"):
				return {}
			var cur_p: int = int(_ctrl.weapon_power(path)) if _slot_of(path) >= 0 else int(wd.base_power)
			var step_f: int = SLOT_GROWTH.forge_step_for(float(wd.base_power))
			return {"id": "forge", "family": wd.weapon_name, "name": "锋铸", "hint": "更高攻",
				"desc": "基础攻击 %d → %d（+25%% 折算 +%d，保底 +4）" % [cur_p, cur_p + step_f, step_f]}
		"tune":
			if _tune_count(path) >= IMPRINT_MAX:
				return {}
			var tgt: Dictionary = tune_target(path)
			if tgt.is_empty():
				return {}
			return {"id": "tune", "family": wd.weapon_name, "name": "调律", "hint": "更多格",
				"desc": "「%s」权重 +%d：%s" % [_sym_name(tgt["sym"]), TUNE_STEP, "；".join(tgt["lines"])]}
		"calibrate":
			if not _can_general(path, "calibrate"):
				return {}
			var hit: float = _ctrl.weapon_hit(path)
			if hit > HIT_NEAR_CAP:
				return {}
			return {"id": "calibrate", "family": wd.weapon_name, "name": "校准", "hint": "更准更暴",
				"desc": "命中率 %d%% → %d%%（+8%%）＋非三连单格暴击率 +10%%" % [
					int(round(hit * 100.0)), int(round(minf(1.0, hit + HIT_STEP) * 100.0))]}
		"tyrant":
			if not _can_general(path, "tyrant"):
				return {}
			var cm: float = float(wd.crit_mult) + crit_bonus(path)
			if cm <= 1.0:
				return {}
			return {"id": "tyrant", "family": wd.weapon_name, "name": "暴虐", "hint": "更高暴击",
				"desc": "三连暴击倍率 ×%.2f → ×%.2f" % [cm, cm + CRIT_STEP]}
	return {}


# 调律目标：本武器符号中权重最高、且 +1 能真实改变带子格数者（无则为空字典）。
# 格数口径与 build_strips 相同（ReelPreview.diff_lines），不改变实际带子则不算有效。
func tune_target(path: String) -> Dictionary:
	var wd: WeaponData = load(path)
	if wd == null:
		return {}
	var syms: Array = []
	for sw in wd.symbols:
		if sw != null and sw.symbol != null:
			syms.append([float(sw.weight), sw.symbol.resource_path])
	syms.sort_custom(func(a, b): return a[0] > b[0])
	var before_tune: Dictionary = tune_map()
	for s in syms:
		var after_tune: Dictionary = before_tune.duplicate(true)
		var row: Dictionary = after_tune.get(path, {}).duplicate()
		row[s[1]] = int(row.get(s[1], 0)) + TUNE_STEP
		after_tune[path] = row
		var lines: Array = ReelPreview.diff_lines(_ctrl.selected_loadout, _ctrl.selected_loadout,
			_ctrl.selected_skills, _ctrl.selected_charms, _ctrl.room_element_mult,
			_ctrl._reward_system.run_symbol_bonus, _ctrl.deprived_level, _ctrl.pending_chaos,
			int(_ctrl.boss_trash), before_tune, after_tune,
			_ctrl._forge_styles.preview_map() if _ctrl._forge_styles != null else {},
			_ctrl._forge_styles.preview_map() if _ctrl._forge_styles != null else {})
		if not lines.is_empty():
			return {"sym": s[1], "lines": lines}
	return {}


# 选定铭印：写入运行时状态并消耗一次欠选。调律可在选定时传入展示时冻结的目标符号；
# 未传则重新计算（旧调用路径 / 直接 choose 的测试）。
func choose(path: String, id: String, sym_path: String = "") -> bool:
	var slot: int = _slot_of(path)
	if id == "forge" or id == "calibrate" or id == "tyrant":
		# 通用数值铭印写槽位：预算与单项上限都按槽位计，换装不复制、不刷新。
		if slot < 0 or _ctrl == null or _ctrl.weapon_slots == null:
			return false
		var wd0: WeaponData = load(path)
		var crit_now: float = (float(wd0.crit_mult) if wd0 != null else 1.0) + float(_ctrl.weapon_slots.crit_bonus(slot))
		if not _ctrl.weapon_slots.can_choose(slot, id, _ctrl.weapon_hit(path), crit_now, 1.0, HIT_NEAR_CAP):
			return false
		if not _ctrl.weapon_slots.choose(slot, id):
			return false
	elif id == "tune":
		var im: Dictionary = _imprint_of(path)
		if _tune_count(path) >= IMPRINT_MAX:
			return false
		var target := sym_path
		if target == "":
			target = String(tune_target(path).get("sym", ""))
		if target == "":
			return false
		var tune: Dictionary = im["tune"]
		tune[target] = int(tune.get(target, 0)) + TUNE_STEP
		imprints[path] = im
	else:
		return false
	var idx := owed.find(path)
	if idx >= 0:
		owed.remove_at(idx)
	_ctrl.hud._log("⚒ 铭印「%s」→ %s" % [String(IMPRINT_NAMES.get(id, id)), display_name(path)])
	return true


# 锋铸累计基础攻击加成。2026-11-15：归属改为武器槽（换装立即继承）。
const SLOT_GROWTH = preload("res://scripts/systems/weapon_slot_growth.gd")

func forge_bonus(path: String) -> int:
	var slot: int = _slot_of(path)
	var wd: WeaponData = load(path)
	if slot < 0 or wd == null:
		return 0
	return int(_ctrl.weapon_slots.forge_bonus(slot, float(wd.base_power)))


# G7-A S2 校准：累计命中率加成（duel_controller.weapon_hit 读取，走既有的 delta 通道）。
func hit_bonus(path: String) -> float:
	var slot: int = _slot_of(path)
	return 0.0 if slot < 0 else float(_ctrl.weapon_slots.hit_bonus(slot))


# G7-A S2 暴虐：累计三连暴击倍率加成（reel_system 构建 _item_crit_map 时并入既有字段）。
func crit_bonus(path: String) -> float:
	var slot: int = _slot_of(path)
	return 0.0 if slot < 0 else float(_ctrl.weapon_slots.crit_bonus(slot))


# 调律：武器路径 -> {符号路径: 额外权重}（build_pool 与 ReelPreview 共用同一份口径）。
func tune_map() -> Dictionary:
	var out := {}
	for path in imprints:
		var tune: Dictionary = imprints[path]["tune"]
		if not tune.is_empty():
			out[path] = tune.duplicate()
	return out


func tune_bonus(path: String, sym_path: String) -> float:
	return float(tune_map().get(path, {}).get(sym_path, 0))


# 武器区文案：R 等级 + 熟练进度（满级后显示累计）。非武器路径返回空串。
func progress_text(path: String) -> String:
	if not (load(path) is WeaponData):
		return ""
	var lv: int = r_level(path)
	var m: int = int(mastery.get(path, 0))
	if lv >= 4:
		return "R%d · 熟练 %d（满级）" % [lv, m]
	return "R%d · 熟练 %d/%d" % [lv, m, _next_threshold(lv)]


# 铭印文案：四类铭印次数（无则为空串）。
# 铭印文案：通用数值来自槽位，调律来自武器自身（两段分开写，避免继续混成一行）。
func imprint_text(path: String) -> String:
	var parts: Array[String] = []
	var slot: int = _slot_of(path)
	if slot >= 0 and _ctrl != null and _ctrl.weapon_slots != null:
		var slot_text: String = String(_ctrl.weapon_slots.describe(slot))
		if slot_text != "":
			parts.append("槽位 " + slot_text)
	if _tune_count(path) > 0:
		parts.append("调律×%d" % _tune_count(path))
	return " · ".join(parts)


# P0-2：本局铭印总数（HUD 摘要行用）。
func imprint_total() -> int:
	var n := 0
	if _ctrl != null and _ctrl.weapon_slots != null:
		for i in range(_ctrl.weapon_slots.SLOT_COUNT):
			n += int(_ctrl.weapon_slots.total(i))
	for path in imprints:
		n += _tune_count(path)
	return n


# P0-2：本局铭印方向摘要（HUD tooltip / 成长结算页头用）。
func summary_line() -> String:
	var counts := {"forge": 0, "tune": 0, "calibrate": 0, "tyrant": 0}
	if _ctrl != null and _ctrl.weapon_slots != null:
		for i in range(_ctrl.weapon_slots.SLOT_COUNT):
			for k in ["forge", "calibrate", "tyrant"]:
				counts[k] += int(_ctrl.weapon_slots.count(i, k))
	for path in imprints:
		counts["tune"] += _tune_count(path)
	if counts["forge"] + counts["tune"] + counts["calibrate"] + counts["tyrant"] == 0:
		return "铭印：无"
	var parts: Array[String] = []
	for id in ["forge", "tune", "calibrate", "tyrant"]:
		if counts[id] > 0:
			parts.append("%s×%d" % [String(IMPRINT_NAMES[id]), counts[id]])
	return "铭印 " + "·".join(parts)


func display_name(path: String) -> String:
	var wd: WeaponData = load(path)
	return wd.weapon_name if wd != null else path


# T3 阶段 1：归档武器（不新增熟练；已有熟练仅展示）。
func _is_archived(path: String) -> bool:
	var res: Resource = load(path)
	return res != null and res.get("archived") == true


func _tune_count(path: String) -> int:
	var n := 0
	for v in _imprint_of(path)["tune"].values():
		n += int(v)
	return n


# 校准 / 暴虐次数（旧记录没有这两个键时按 0 处理）。
# 通用铭印（forge/calibrate/tyrant）的计数来自**槽位**；调律仍来自武器自身。
func _imprint_count(path: String, key: String) -> int:
	if key == "tune":
		return _tune_count(path)
	var slot: int = _slot_of(path)
	if slot < 0 or _ctrl == null or _ctrl.weapon_slots == null:
		return 0
	return int(_ctrl.weapon_slots.count(slot, key))


func _slot_of(path: String) -> int:
	if _ctrl == null or not _ctrl.has_method("slot_of"):
		return -1
	return int(_ctrl.slot_of(path))


func _weapon_settled(path: String) -> bool:
	var wd: WeaponData = load(path)
	if wd == null:
		return false
	var wid: String = str(wd.resource_path).get_file().get_basename()
	for sw in wd.symbols:
		if sw == null or sw.symbol == null:
			continue
		if _settled.has(wid + "|" + sw.symbol.resource_path) or _settled.has(sw.symbol.resource_path):
			return true
	return false


# 该武器所在槽是否还能选某一项通用铭印（预算 + 单项上限）。
# 未装备的武器（池检查 / 商店预览 / 图鉴）按「空槽视角」判断：不读也不写任何槽位，
# 只回答「这类候选在原则上是否可能」——否则整池未装备武器都会没有候选。
func _can_general(path: String, kind: String) -> bool:
	if _ctrl == null or _ctrl.weapon_slots == null:
		return false
	var slot: int = _slot_of(path)
	if slot < 0:
		var wd_any: WeaponData = load(path)
		match kind:
			"calibrate":
				return true
			"tyrant":
				return wd_any != null and float(wd_any.crit_mult) > 1.0
			_:
				return true
	var wd: WeaponData = load(path)
	var crit_now: float = (float(wd.crit_mult) if wd != null else 1.0) + float(_ctrl.weapon_slots.crit_bonus(slot))
	return bool(_ctrl.weapon_slots.can_choose(slot, kind, _ctrl.weapon_hit(path), crit_now, 1.0, HIT_NEAR_CAP))


func _imprint_of(path: String) -> Dictionary:
	if not imprints.has(path):
		imprints[path] = {"forge": 0, "tune": {}, "calibrate": 0, "tyrant": 0}
	return imprints[path]


func _sym_name(sym_path: String) -> String:
	var s: SymbolData = load(sym_path)
	return s.label if s != null and s.label != "" else sym_path


# R2 精锻（槽位）与 R3 觉醒欠选解耦；跨 R4 自动激活并推入横幅。
func _track_rank_changes(path: String, before: int, after: int) -> void:
	if 2 > before and 2 <= after:
		if not owed.has(path):
			owed.append(path)
		_emit_rank_banner("⚒ 精锻就绪：%s R2" % display_name(path))
	if 3 > before and 3 <= after:
		var wa = _ctrl.get("_weapon_awakening") if _ctrl != null else null
		var already: bool = wa != null and wa.has_awakening(path)
		if not already and not owed_awaken.has(path):
			owed_awaken.append(path)
		_emit_rank_banner("✦ 觉醒就绪：%s R3" % display_name(path))
	if 4 > before and 4 <= after:
		_emit_rank_banner("✦ 神铸达成：%s R4" % display_name(path))


func _emit_rank_banner(text: String) -> void:
	banner_events.append(text)
	if _ctrl != null and _ctrl.hud != null:
		_ctrl.hud._log(text)
		if _ctrl.hud.has_method("show_pattern_banner") and _ctrl.hud.is_inside_tree():
			_ctrl.hud.show_pattern_banner(text, Color(1.0, 0.84, 0.25))
		if _ctrl.get("reel_system") != null and _ctrl.reel_system.get("_sfx_win") != null:
			_ctrl.reel_system._sfx_win.play()


# 中后期换装起步熟练：ACT1=0 / ACT2=3 / ACT3=5，仅抬不降、幂等。
func ensure_act_floor(path: String, act: int) -> void:
	var wd = load(path)
	if wd == null or wd.get("archived") == true:
		return
	var target := 0
	if int(act) >= 3:
		target = 5
	elif int(act) == 2:
		target = 3
	if int(mastery.get(path, 0)) < target:
		mastery[path] = target
		if _ctrl != null and _ctrl.hud != null:
			_ctrl.hud._log("⚒ 换装起步熟练：%s → R%d（熟练 %d）" % [display_name(path), r_level(path), target])
	if target >= 3:
		var slot: int = _slot_of(path)
		if slot >= 0 and not _floor_r2_checked.has(path):
			_floor_r2_checked[path] = true
			var slot_used_r2: bool = (int(_ctrl.weapon_slots.total(slot)) > 0 if (_ctrl != null and _ctrl.weapon_slots != null) else false) or _tune_count(path) > 0
			if not slot_used_r2 and not owed.has(path):
				owed.append(path)


func awakening_choices(path: String) -> Array:
	if _ctrl != null and _ctrl.get("_weapon_awakening") != null:
		return _ctrl._weapon_awakening.choices_for(path)
	return []


# 校准铭印额外非三连单格暴击率（供 combat_system 非三连暴击分支读取）。
func single_crit_bonus_for_source(source_id: String) -> float:
	if _ctrl == null or _ctrl.weapon_slots == null or source_id == "":
		return 0.0
	for p in _ctrl.selected_loadout:
		if String(p).get_file().get_basename() == source_id:
			var slot: int = _slot_of(String(p))
			if slot >= 0:
				return float(_ctrl.weapon_slots.single_crit_bonus(slot))
	return 0.0


func _next_threshold(lv: int) -> int:
	return int(R_THRESHOLDS.get(lv + 1, R_THRESHOLDS[4]))
