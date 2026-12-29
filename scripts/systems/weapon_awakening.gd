extends RefCounted

# WeaponAwakening — Sprint 2B-R：12 把 Rare/Epic 武器固有被动（装备即生效，零练级零弹窗）。
# 不注册 class_name，由 DuelController 经 preload 持有；全程零全局 RNG（禁止 randf/randi）。
#
# 左卡按 WeaponData.archetype（0 LIGHT / 1 MEDIUM / 2 HEAVY / 3 MAGIC）4 选 1；
# 右卡 Common/Uncommon 按 element 6 选 1，Rare/Epic（7+5=12 把）12 个专属招牌各 1。
# R4 数值档位规则（is_r4 统一传这里）：
#   - 比例类参数 r_ratio(v)：v × 1.25（+25% 相对增幅，如追击 40%→50%、爆裂 60%→75%）；
#   - 固定层数 / 固定点数 / 削甲点数 r_flat(v)：v + 1（如挂毒 2→3、穿透上限 24→25）；
#   - 敌攻削弱乘区 slow_mult(v)：v - 0.05（×0.85 → ×0.80，强化减攻不反向增伤）。

const ARCH_CARDS := {
	0: {"id": "arch_shadow_pair", "name": "连影", "word": "连影!",
		"desc": "同回合本武器恰好 2 个攻击格（2 连）时，这两格造成额外 40% 伤害（1.4× 轻暴击效果）。"},
	1: {"id": "arch_follow_up", "name": "借势", "word": "借势!",
		"desc": "同回合产生护盾、治疗或副手攻击时，追加 1 次 40% 副手攻击的追击（无副手取自身 40%）。"},
	2: {"id": "arch_siege_break", "name": "破城", "word": "破城!",
		"desc": "本武器攻击符号 2 连即可破甲；攻击无护甲目标时本武器伤害 +30%。"},
	3: {"id": "arch_arcane_surge", "name": "涌流", "word": "涌流!",
		"desc": "本回合对敌挂出异常状态时本武器元素伤害 +15%；本武器 3 连时最高层 DoT +1（无 DoT 挂 1 层本武器异常）。"},
}

const ELEM_CARDS := {
	"fire": {"id": "elem_ember_flare", "name": "余烬爆燃", "word": "燃爆!",
		"desc": "攻击命中且敌有灼烧时追加 当前灼烧层×3 穿透（不消层，单次上限 24）。"},
	"ice": {"id": "elem_frost_chime", "name": "霜鸣彻骨", "word": "霜鸣!",
		"desc": "每次挂霜额外 +1 层；敌霜冻 ≥4 层时本武器伤害 +20%。"},
	"poison": {"id": "elem_rot_spread", "name": "腐骨蔓延", "word": "蔓延!",
		"desc": "攻击命中额外挂 1 层毒；敌中毒 ≥5 层时本武器普通伤害 25% 转穿透。"},
	"light": {"id": "elem_holy_aegis", "name": "圣裁回护", "word": "回护!",
		"desc": "攻击命中获得 +3 护盾；本武器 3 连额外回复 6 HP（溢出走 on_heal_overflow）。"},
	"dark": {"id": "elem_shadow_cull", "name": "暗影处刑", "word": "处刑!",
		"desc": "目标 HP <40% 时本武器伤害 +30% 且普通伤害 25% 转穿透。"},
	"none": {"id": "elem_tempered_edge", "name": "百炼破防", "word": "破防!",
		"desc": "本武器普通攻击 25% 转穿透；命中且有护甲时先额外削减 6 点护甲。"},
}

# key = 武器 basename（无 .tres）
const SIG_CARDS := {
	"fire_sword": {"id": "sig_fire_sword", "name": "烈焰裁刃", "word": "裁刃!",
		"desc": "本武器火系伤害 +25%，每次命中额外附 1 层灼烧。"},
	"inferno_axe": {"id": "sig_inferno_axe", "name": "炼狱裂甲", "word": "裂甲!",
		"desc": "本武器攻击先削 10 甲，并按当前灼烧层×4 追加穿透（不消层，上限 28）。"},
	"ice_gun": {"id": "sig_ice_gun", "name": "极寒穿刺", "word": "穿刺!",
		"desc": "本武器普通伤害 35% 转穿透；目标有霜冻时本武器伤害额外 +20%。"},
	"ice_staff": {"id": "sig_ice_staff", "name": "霜晶共鸣", "word": "霜晶!",
		"desc": "每次挂霜额外 +1 层；本回合命中后敌霜冻 ≥4 层时敌方本次攻击额外 ×0.85。"},
	"holy_sword": {"id": "sig_holy_sword", "name": "圣辉裁决", "word": "圣辉!",
		"desc": "攻击命中追加 40% 面板攻击的光系穿透齐射，并净化自身 1 个可净化负面。"},
	"plague_reaper": {"id": "sig_plague_reaper", "name": "瘟疫收割", "word": "收割!",
		"desc": "攻击命中立即触发当前毒伤 40% 穿透爆裂（不消层，无毒保底 8 穿透）。"},
	"night_scythe": {"id": "sig_night_scythe", "name": "夜幕收割", "word": "夜幕!",
		"desc": "目标 HP <50% 时本武器伤害 +25% 且普通伤害 45% 转穿透。"},
	"flame_staff": {"id": "sig_flame_staff", "name": "焚世余震", "word": "余震!",
		"desc": "本回合落入废铁/未命中格时，每格转化为 1 次 60% 面板攻击的火焰穿透余震并挂 1 灼烧（最多 2 格）。"},
	"absolute_zero": {"id": "sig_absolute_zero", "name": "零度领域", "word": "零度!",
		"desc": "每次命中叠 2 层霜冻；敌霜冻 ≥5 层时普通伤害 45% 转穿透且敌攻额外 ×0.85。"},
	"venom_queen": {"id": "sig_venom_queen", "name": "毒后降临", "word": "毒后!",
		"desc": "攻击命中挂 2 层毒并立即触发当前毒伤 60% 穿透爆裂（不消层，无毒保底 12 穿透）。"},
	"sunforged_blade": {"id": "sig_sunforged_blade", "name": "日铸圣光", "word": "圣光!",
		"desc": "攻击命中追加 50% 面板攻击的光系穿透齐射、回 5 HP（溢出走 on_heal_overflow）并净化自身 1 个负面。"},
	"eclipse_blade": {"id": "sig_eclipse_blade", "name": "蚀日终焉", "word": "蚀日!",
		"desc": "攻击先削 10 甲；目标 HP <60% 时伤害 +30% 且普通伤害 50% 转穿透。"},
}

const W_ELEMENT_DIR := "res://resources/weapon_templates/"

var _ctrl = null
var enabled: bool = true                # 固有被动结算总开关（默认开启；A/B 契约测试可临时关闭对照）
var chosen: Dictionary = {}             # 武器路径 -> 已选 R3 觉醒 id（本局生效）
var fire_counts: Dictionary = {}        # 觉醒 id / "R4_GODFORGE" -> 本局累计触发次数
var last_turn_triggers: Array = []      # 最近一次 apply_turn 实际触发的键列表（含 R3 id 与 R4 路径键）


func _init(ctrl) -> void:
	_ctrl = ctrl


func reset_run() -> void:
	enabled = true
	chosen.clear()
	fire_counts.clear()
	last_turn_triggers.clear()


static func r_ratio(v: float, is_r4: bool) -> float:
	return v * (1.25 if is_r4 else 1.0)


static func r_flat(v: int, is_r4: bool) -> int:
	return v + (1 if is_r4 else 0)


static func slow_mult(base: float, is_r4: bool) -> float:
	return base - (0.05 if is_r4 else 0.0)


func _wid(path: String) -> String:
	return String(path).get_file().get_basename()


func left_card(path: String) -> Dictionary:
	var wd = load(path)
	if wd == null:
		return {}
	var arch := int(wd.archetype)
	var d: Dictionary = (ARCH_CARDS.get(arch, ARCH_CARDS[1]) as Dictionary).duplicate(true)
	d["side"] = "left"
	d["aw_kind"] = "arch"
	return d


func right_card(path: String) -> Dictionary:
	var wd = load(path)
	if wd == null:
		return {}
	var rar := String(wd.rarity)
	var wid := _wid(path)
	var d: Dictionary
	if (rar == "rare" or rar == "epic") and SIG_CARDS.has(wid):
		d = (SIG_CARDS[wid] as Dictionary).duplicate(true)
		d["aw_kind"] = "sig"
	else:
		var el := String(wd.element)
		d = (ELEM_CARDS.get(el, ELEM_CARDS["none"]) as Dictionary).duplicate(true)
		d["aw_kind"] = "elem"
	d["side"] = "right"
	return d


# R3 觉醒二选一：固定 [左卡, 右卡]，展示与校验同一来源，零 RNG。
func choices_for(path: String) -> Array:
	var l := left_card(path)
	var r := right_card(path)
	if l.is_empty() or r.is_empty():
		return []
	return [l, r]


# 方案 1：R3 觉醒二选一与 R4 神铸已退役；保留只读/兼容接口但不再产生觉醒或神铸。
func choose(_path: String, _aw_id: String) -> bool:
	return false


func def_for_id(path: String, aw_id: String) -> Dictionary:
	for c in choices_for(path):
		if String((c as Dictionary)["id"]) == aw_id:
			return c
	return {}


func chosen_id(_path: String) -> String:
	return ""


func has_awakening(_path: String) -> bool:
	return false


func chosen_def(_path: String) -> Dictionary:
	return {}


func is_r4(_path: String) -> bool:
	return false


func pierce_at_for(_path: String) -> int:
	return 3


# 12 把 Rare/Epic 固有被动查询（纯资源表，零 RNG，不依赖局内状态）。
static func passive_def_for(path: String) -> Dictionary:
	if path == "" or not SIG_CARDS.has(path.get_file().get_basename()):
		return {}
	var wd = load(path)
	if wd == null or bool(wd.get("archived")):
		return {}
	var d: Dictionary = (SIG_CARDS[path.get_file().get_basename()] as Dictionary).duplicate(true)
	d["path"] = path
	return d


func passive_def(path: String) -> Dictionary:
	return passive_def_for(path)


static func passive_line_for(path: String) -> String:
	var d := passive_def_for(path)
	if d.is_empty():
		return ""
	return "★ 专属被动 · %s：%s" % [String(d["name"]), String(d["desc"])]


func passive_line(path: String) -> String:
	return passive_line_for(path)


# 战斗账本开关：当前装备中含 12 把固有被动武器时开启 _aw_src_elem 账本（供转穿透同口径扣桶）。
func tracking_active() -> bool:
	if _ctrl == null:
		return false
	for p in _ctrl.selected_loadout:
		if not passive_def(String(p)).is_empty():
			return true
	return false


func fire_count(aw_id: String) -> int:
	return int(fire_counts.get(aw_id, 0))


func summary_lines(path: String) -> Array[String]:
	var out: Array[String] = []
	var pl := passive_line(path)
	if pl != "":
		out.append(pl)
	return out


func tooltip_text(path: String) -> String:
	return passive_line(path)


# ---------------------------------------------------------------------------
# 战斗结算钩子：在 _apply_patterns 后、_apply_circuits / _phase_attack 前调用。
# 全部伤害写入 acc（dmg/pierce/元素桶同步），直接削甲在 _phase_attack 前生效，
# 直接挂状态走 add_enemy_status，护盾/治疗写玩家真实值并处理溢出回调；零 RNG。
# ---------------------------------------------------------------------------

func apply_turn(acc: Dictionary) -> void:
	last_turn_triggers.clear()
	if not enabled or _ctrl == null or not acc.has("dmg"):
		return
	if not acc.has("lines"):
		acc["lines"] = []
	for path_v in _ctrl.selected_loadout:
		var path := String(path_v)
		_process_weapon(path, acc)


func _process_weapon(path: String, acc: Dictionary) -> void:
	var wd = load(path)
	if wd == null or wd.get("archived") == true:
		return
	var pdef := passive_def(path)
	if pdef.is_empty():
		return
	var aid := String(pdef["id"])
	var wid := _wid(path)
	var w_elem := String(wd.element)
	var src_elem: Dictionary = _src_elem_map(acc, wid, w_elem)
	var src_sum := _sum_map(src_elem)
	var src_dmg := float((acc.get("source_dmg", {}) as Dictionary).get(wid, 0.0))
	var hit := src_dmg > 0.0 or src_sum > 0.0
	var trash_count := _trash_cells()

	var enemy_st: Dictionary = _ctrl.enemy_status if _ctrl.get("enemy_status") is Dictionary else {}
	var frost0 := int(enemy_st.get("frost", 0))
	var burn0 := int(enemy_st.get("burn", 0))
	var poison0 := int(enemy_st.get("poison", 0))
	var hp_max := maxf(1.0, float(_ctrl.enemy_hp_max))
	var hp_ratio := float(_ctrl.enemy_hp) / hp_max

	var status_ops := {}
	var bonus_ratio := 0.0
	var pierce_ratio := 0.0
	var armor_cut := 0
	var heal_amount := 0.0
	var extra_pierce := 0.0
	var extra_atk_slow := 1.0
	var fired := false

	match aid:
		"sig_fire_sword":
			bonus_ratio += 0.25
			if hit:
				_add_map_int(status_ops, "burn", 1)
				fired = true
		"sig_inferno_axe":
			if hit:
				armor_cut += 10
				extra_pierce += minf(28.0, float(burn0) * 4.0)
				fired = true
		"sig_ice_gun":
			pierce_ratio += 0.35
			if frost0 > 0:
				bonus_ratio += 0.20
			if hit:
				fired = true
		"sig_ice_staff":
			if hit:
				_add_map_int(status_ops, "frost", 1)
				fired = true
			if hit and frost0 + int(status_ops.get("frost", 0)) >= 4:
				extra_atk_slow *= 0.85
				fired = true
		"sig_holy_sword":
			if hit:
				extra_pierce += float(_ctrl.weapon_power(path)) * 0.40
				_purify_player()
				fired = true
		"sig_plague_reaper":
			if hit:
				extra_pierce += _poison_burst(poison0, 0.40, 8)
				fired = true
		"sig_night_scythe":
			if hit and hp_ratio < 0.50:
				bonus_ratio += 0.25
				pierce_ratio += 0.45
				fired = true
		"sig_flame_staff":
			var n_use := mini(2, trash_count)
			if n_use > 0:
				extra_pierce += float(_ctrl.weapon_power(path)) * 0.60 * float(n_use)
				_add_map_int(status_ops, "burn", n_use)
				fired = true
		"sig_absolute_zero":
			if hit:
				_add_map_int(status_ops, "frost", 2)
				fired = true
			if frost0 + int(status_ops.get("frost", 0)) >= 5:
				pierce_ratio += 0.45
				extra_atk_slow *= 0.85
				fired = true
		"sig_venom_queen":
			if hit:
				_add_map_int(status_ops, "poison", 2)
				extra_pierce += _poison_burst(poison0, 0.60, 12)
				fired = true
		"sig_sunforged_blade":
			if hit:
				extra_pierce += float(_ctrl.weapon_power(path)) * 0.50
				heal_amount += 5.0
				_purify_player()
				fired = true
		"sig_eclipse_blade":
			if hit:
				armor_cut += 10
				fired = true
			if hit and hp_ratio < 0.60:
				bonus_ratio += 0.30
				pierce_ratio += 0.50

	# 落地顺序固定：削甲 → 状态层 → 敌攻削弱 → 普通伤害增益 → 桶内转穿透 → 额外穿透/治疗。
	if armor_cut > 0 and _ctrl.enemy_armor != null:
		var real_cut := mini(maxi(0, int(_ctrl.enemy_armor)), armor_cut)
		_ctrl.enemy_armor = maxi(0, int(_ctrl.enemy_armor) - real_cut)
	if extra_atk_slow != 1.0:
		_ctrl._pattern_enemy_atk_mult = float(_ctrl._pattern_enemy_atk_mult) * extra_atk_slow
	var st_keys: Array = status_ops.keys()
	st_keys.sort()
	for stk in st_keys:
		var n_st := int(status_ops[stk])
		if n_st > 0 and _ctrl.has_method("add_enemy_status"):
			_ctrl.add_enemy_status(String(stk), n_st)

	_apply_ratio_bonus(acc, src_elem, bonus_ratio)
	if bonus_ratio > 0.0 and src_sum > 0.0 and not fired:
		fired = true
	var total_pierce_ratio := minf(0.80, pierce_ratio)
	if total_pierce_ratio > 0.0:
		_convert_source_pierce(acc, src_elem, total_pierce_ratio)
	if extra_pierce > 0.0:
		acc["pierce"] = float(acc.get("pierce", 0.0)) + extra_pierce
	if heal_amount > 0.0:
		_heal_with_overflow(heal_amount, acc)

	if fired:
		_record_trigger(acc, aid, String(pdef.get("word", "被动!")),
			"★ 固有被动「%s」触发（%s）" % [String(pdef.get("name", aid)), _display_name(path)])


# ---- 内部纯工具 ----

func _record_trigger(acc: Dictionary, key: String, word: String, line: String) -> void:
	last_turn_triggers.append(key)
	fire_counts[key] = int(fire_counts.get(key, 0)) + 1
	if acc.get("pending_enemy_pops") is Array:
		(acc["pending_enemy_pops"] as Array).append({"text": word, "color": Color(1.0, 0.78, 0.25)})
	if acc.has("lines"):
		acc["lines"].append(line)


func _src_elem_map(acc: Dictionary, wid: String, w_elem: String) -> Dictionary:
	var ledger = acc.get("_aw_src_elem")
	if ledger is Dictionary and (ledger as Dictionary).has(wid) and (ledger as Dictionary)[wid] is Dictionary:
		return ((ledger as Dictionary)[wid] as Dictionary).duplicate(true)
	# 直调测试未走 contribute 账本时的只读回退：按 source_dmg 映射到武器元素。
	var sd := float((acc.get("source_dmg", {}) as Dictionary).get(wid, 0.0))
	if sd > 0.0:
		return {w_elem: sd}
	return {}


func _sum_map(d: Dictionary) -> float:
	var s := 0.0
	for k in d.keys():
		s += float(d[k])
	return s


func _add_map_amount(d: Dictionary, key: String, val: float) -> void:
	d[key] = float(d.get(key, 0.0)) + val


func _add_map_int(d: Dictionary, key: String, val: int) -> void:
	d[key] = int(d.get(key, 0)) + val


# R4 无甲直接伤害并入 flat_normal（与觉醒额外普通伤害合并一次写账）。
func _add_map_sum_bonus(src_elem: Dictionary, flat_normal: Dictionary, ratio: float) -> void:
	if ratio <= 0.0:
		return
	var keys: Array = src_elem.keys()
	keys.sort()
	for k in keys:
		_add_map_amount(flat_normal, String(k), float(src_elem[k]) * ratio)


func _apply_ratio_bonus(acc: Dictionary, src_elem: Dictionary, ratio: float) -> void:
	if ratio <= 0.0:
		return
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	var keys: Array = src_elem.keys()
	keys.sort()
	for k in keys:
		var bonus := float(src_elem[k]) * ratio
		acc["dmg"] = float(acc["dmg"]) + bonus
		bucket[String(k)] = float(bucket.get(String(k), 0.0)) + bonus


func _apply_flat_normal(acc: Dictionary, flat_map: Dictionary) -> void:
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	var keys: Array = flat_map.keys()
	keys.sort()
	for k in keys:
		var v := float(flat_map[k])
		if v <= 0.0:
			continue
		acc["dmg"] = float(acc["dmg"]) + v
		bucket[String(k)] = float(bucket.get(String(k), 0.0)) + v


# 与 Sprint 2A _convert_buckets_pierce 同口径：只从该来源普通伤害份额与当前桶中取较小值，同步扣桶与 acc["dmg"]。
func _convert_source_pierce(acc: Dictionary, src_elem: Dictionary, ratio: float) -> float:
	var bucket: Dictionary = acc["dmg_bucket_by_elem"]
	var moved := 0.0
	var keys: Array = src_elem.keys()
	keys.sort()
	for k in keys:
		var e := String(k)
		var share := float(src_elem[k])
		if share <= 0.0:
			continue
		var take := minf(share * ratio, maxf(0.0, float(bucket.get(e, 0.0))))
		bucket[e] = maxf(0.0, float(bucket.get(e, 0.0)) - take)
		acc["dmg"] = float(acc["dmg"]) - take
		moved += take
	if moved > 0.0:
		acc["pierce"] = float(acc.get("pierce", 0.0)) + moved
	return moved


func _poison_burst(poison0: int, ratio: float, fallback: int) -> float:
	if poison0 <= 0:
		return float(fallback)
	var base := float(_ctrl.status_system.status_base("poison")) if _ctrl.status_system != null else 9.0
	var mult: float = ElementCounter.multiplier("poison", String(_ctrl.enemy_element))
	var boost := 1.0
	if int(_ctrl.deprived_level) < 1:
		boost = float(_ctrl.charm_status_boost)
	return float(poison0) * base * mult * boost * ratio


func _heal_with_overflow(amount: float, acc: Dictionary) -> void:
	var amt := int(round(amount))
	if amt <= 0:
		return
	var missing := maxi(0, int(_ctrl.player_hp_max) - int(_ctrl.player_hp))
	var gain := mini(amt, missing)
	var overflow := maxi(0, amt - missing)
	if gain > 0:
		_ctrl.player_hp = int(_ctrl.player_hp) + gain
		acc["heal_gain"] = int(acc.get("heal_gain", 0)) + gain
		if acc.get("pending_player_pops") is Array:
			(acc["pending_player_pops"] as Array).append({"text": "✚ +%d" % gain, "color": Color(0.45, 1.0, 0.6)})
	if overflow > 0 and _ctrl.charm_effects != null:
		_ctrl.charm_effects.on_heal_overflow(overflow)


func _purify_player() -> void:
	if _ctrl.charm_effects != null and _ctrl.charm_effects.has_method("_purify_one_player_negative"):
		_ctrl.charm_effects._purify_one_player_negative()
	elif _ctrl.debuffs != null:
		_ctrl.debuffs.purify_one(_ctrl)


func _offhand_path(my_path: String) -> String:
	for p in _ctrl.selected_loadout:
		if String(p) != my_path:
			return String(p)
	return ""


func _weapon_attack_cells(wid: String) -> int:
	var n := 0
	for c in range(_ctrl.grid.size()):
		if c in _ctrl.frozen_cols or c in _ctrl.lock_cols or c in _ctrl.confused_cols:
			continue
		if _ctrl.grid[c].is_empty():
			continue
		var sym = _ctrl.grid[c][0]
		if sym == null or not (String(sym.kind) in ["damage", "special"]):
			continue
		var src := ""
		if _ctrl.grid_src.size() > c and not _ctrl.grid_src[c].is_empty():
			src = String(_ctrl.grid_src[c][0])
		if src == wid:
			n += 1
	return n


func _trash_cells() -> int:
	var n := 0
	for c in range(_ctrl.grid.size()):
		if c in _ctrl.frozen_cols or c in _ctrl.lock_cols:
			continue
		if _ctrl.grid[c].is_empty() or _ctrl.grid[c][0] == null:
			n += 1
			continue
		if String(_ctrl.grid[c][0].kind) == "trash":
			n += 1
	return n


func _turn_has_new_status(acc: Dictionary) -> bool:
	if not (acc.get("status_stacks", {}) as Dictionary).is_empty():
		return true
	if not (acc.get("pattern_status", {}) as Dictionary).is_empty():
		return true
	# 无状态符号手牌直接给觉醒测试时，若敌人当前已有本回合新上状态（pending 记录）亦视为已挂出
	return not (_ctrl.enemy_status_pending as Dictionary).is_empty()


func _inflicts_family(wd, st: String) -> bool:
	if String(wd.get("status_family")) == st and String(wd.get("status_family")) != "":
		return true
	return false


func _highest_dot_status(st: Dictionary) -> String:
	var best := ""
	var best_n := 0
	for k in ["burn", "poison"]:
		var n := int(st.get(String(k), 0))
		if n > best_n:
			best_n = n
			best = String(k)
	return best


func _fallback_status(wd) -> String:
	var fam := String(wd.get("status_family"))
	if fam != "":
		return fam
	match String(wd.element):
		"fire":
			return "burn"
		"ice":
			return "frost"
		"poison":
			return "poison"
	return "burn"


func _display_name(path: String) -> String:
	var wd = load(path)
	return String(wd.weapon_name) if wd != null else path
