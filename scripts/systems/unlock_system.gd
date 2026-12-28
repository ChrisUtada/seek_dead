extends RefCounted

# P0-2 武器 / 常规护符渐进解锁纯逻辑子系统（不注册 class_name，零全局 RNG）。
# 存储于 meta["unlocks"] = {version, unlocked_weapons, unlocked_charms, stats}，
# 新解锁同步补入 meta["owned_weapons"] / meta["owned_charms"]（只增不删）并立即落盘。

const WEAPON_DIR := "res://resources/weapon_templates/"
const CHARM_DIR := "res://resources/charms/"

const STARTER_WEAPON_IDS := ["iron_sword", "cinder_saber", "frost_dagger", "mace"]
const STARTER_CHARM_IDS := ["guard_charm", "pilgrim_ward"]

# [id, rule_id, tier, clue]
const WEAPON_RULES: Array = [
	["iron_sword", "starter", "初始", "新档默认开放"],
	["cinder_saber", "starter", "初始", "新档默认开放"],
	["frost_dagger", "starter", "初始", "新档默认开放"],
	["mace", "starter", "初始", "新档默认开放"],
	["executioner_axe", "battles3", "T1-A", "累计赢得 3 场战斗"],
	["flintlock", "battles3", "T1-A", "累计赢得 3 场战斗"],
	["glacier_greatsword", "battles3", "T1-A", "累计赢得 3 场战斗"],
	["venom_sickle", "poison10", "T1-B", "累计施加 10 层中毒或击败 1 只毒系怪"],
	["acolyte_blade", "triple1", "T1-C", "触发 1 次有效三连或牌谱"],
	["gloom_saber", "elite1", "T1-D", "累计击败 1 只精英怪"],
	["battle_axe", "break1", "T1-E", "累计触发 1 次破甲"],
	["cinder_cleaver", "act1", "T1-F", "首次通关 ACT1"],
	["frozen_spear", "act1", "T1-F", "首次通关 ACT1"],
	["poison_dagger", "sdmg40", "T2-A", "单局状态伤害达到 40"],
	["dawn_bow", "boss2", "T2-B", "累计击败 2 个不同 Boss"],
	["miasma_staff", "elite3", "T2-C", "累计击败 3 只精英怪"],
	["shadow_dagger", "elite3", "T2-C", "累计击败 3 只精英怪"],
	["abyss_staff", "elite3", "T2-C", "累计击败 3 只精英怪"],
	["fire_sword", "burn_boss", "T2-D", "施加 10 层灼烧且击败 1 个 Boss"],
	["ice_staff", "frost_boss", "T2-E", "施加 10 层霜冻且击败 1 个 Boss"],
	["holy_sword", "act2", "T2-F", "首次通关 ACT2"],
	["inferno_axe", "act2x2_fire", "T3-A", "通关 ACT2 两次或携火系武器通关 ACT2"],
	["ice_gun", "boss4", "T3-B", "累计击败 4 个不同 Boss"],
	["plague_reaper", "elite6", "T3-C", "累计击败 6 只精英怪"],
	["night_scythe", "elite_boss", "T3-D", "经过精英节点并击败该幕 Boss"],
	["flame_staff", "act3boss", "T3-E", "首次击败任意 ACT3 常规 Boss"],
	["absolute_zero", "act3boss", "T3-E", "首次击败任意 ACT3 常规 Boss"],
	["venom_queen", "act3boss", "T3-E", "首次击败任意 ACT3 常规 Boss"],
	["sunforged_blade", "final", "T3-F", "首次通关终局（击败或和解）"],
	["eclipse_blade", "final", "T3-F", "首次通关终局（击败或和解）"],
]

const CHARM_RULES: Array = [
	["guard_charm", "starter", "初始", "新档默认开放"],
	["pilgrim_ward", "starter", "初始", "新档默认开放"],
	["regen_charm", "battles2", "T1-1", "累计赢得 2 场战斗"],
	["resist_charm", "battles2", "T1-1", "累计赢得 2 场战斗"],
	["bone_splinter", "battles2", "T1-1", "累计赢得 2 场战斗"],
	["bulwark_charm", "block40", "T1-2", "累计格挡伤害达到 40"],
	["counter_shield", "block40", "T1-2", "累计格挡伤害达到 40"],
	["ward_charm", "block40", "T1-2", "累计格挡伤害达到 40"],
	["element_charm", "act1", "T1-3", "首次通关 ACT1"],
	["frost_bulwark", "act1", "T1-3", "首次通关 ACT1"],
	["poison_ward", "act1", "T1-3", "首次通关 ACT1"],
	["sharp_charm", "act1", "T1-3", "首次通关 ACT1"],
	["pierce_charm", "elite2", "T2-1", "累计击败 2 只精英怪"],
	["soul_soothe", "elite2", "T2-1", "累计击败 2 只精英怪"],
	["blood_pact", "act1_b5", "T2-2", "通关 ACT1 且累计赢得 5 场战斗"],
	["gambler_mark", "act1_b5", "T2-2", "通关 ACT1 且累计赢得 5 场战斗"],
	["glass_edge", "act1_b5", "T2-2", "通关 ACT1 且累计赢得 5 场战斗"],
	["berserker_nail", "elite4", "T2-3", "累计击败 4 只精英怪"],
	["spore_heart", "elite4", "T2-3", "累计击败 4 只精英怪"],
	["thorn_plate", "elite4", "T2-3", "累计击败 4 只精英怪"],
	["venom_lattice", "elite4", "T2-3", "累计击败 4 只精英怪"],
	["status_charm", "act2", "T2-4", "首次通关 ACT2"],
	["rage_charm", "act2", "T2-4", "首次通关 ACT2"],
	["abyss_bulwark", "boss4", "T3-1", "累计击败 4 个不同 Boss"],
	["cinder_heart", "boss4", "T3-1", "累计击败 4 个不同 Boss"],
	["mirror_charm", "boss4", "T3-1", "累计击败 4 个不同 Boss"],
	["ossuary_charm", "boss4", "T3-1", "累计击败 4 个不同 Boss"],
	["pyre_sigil", "act3boss", "T3-2", "首次击败任意 ACT3 常规 Boss"],
	["redemption_heart", "act3boss", "T3-2", "首次击败任意 ACT3 常规 Boss"],
	["scales_of_judgment", "act3boss", "T3-2", "首次击败任意 ACT3 常规 Boss"],
	["shattered_mirror", "act3boss", "T3-2", "首次击败任意 ACT3 常规 Boss"],
	["crush_seal", "final", "T3-3", "首次通关终局"],
]

const STAT_KEYS := [
	"battles_won", "poison_applied", "poison_enemy_kills", "triples_or_patterns",
	"elites_defeated", "armor_breaks", "act1_clears", "max_run_status_dmg",
	"unique_bosses", "burn_applied", "boss_kills", "frost_applied", "act2_clears",
	"fire_act2_clears", "elite_boss_clears", "act3_boss_clears", "final_clears",
	"total_blocked",
]

static var _wp_cache: Array = []
static var _cp_cache: Array = []
static var _w_by_path: Dictionary = {}
static var _c_by_path: Dictionary = {}

var _ctrl = null
var meta: Dictionary = {}
var _meta_store = null
var _uw: Dictionary = {}
var _uc: Dictionary = {}
var _initialized := false

var session_unlocks: Array = []     # 本局新解锁路径清单（reset_run_state 清空）
var last_unlocked: Array = []       # 最近一次 _evaluate 新解锁路径清单
var _run_status_dmg := 0
var _run_act_elite: Dictionary = {}
var _run_act_cleared: Dictionary = {}
var _run_elite_boss_counted: Dictionary = {}
var _final_clear_done := false


func _init(ctrl = null, meta_dict: Dictionary = {}) -> void:
	_ctrl = ctrl
	if not meta_dict.is_empty():
		meta = meta_dict
	elif _ctrl != null:
		meta = _ctrl.meta
		_meta_store = _ctrl.get("_meta_store")


static func weapon_path(id: String) -> String:
	return WEAPON_DIR + id + ".tres"


static func charm_path(id: String) -> String:
	return CHARM_DIR + id + ".tres"


static func starter_weapon_paths() -> Array:
	var out: Array = []
	for id in STARTER_WEAPON_IDS:
		out.append(weapon_path(String(id)))
	return out


static func starter_charm_paths() -> Array:
	var out: Array = []
	for id in STARTER_CHARM_IDS:
		out.append(charm_path(String(id)))
	return out


static func catalog_paths(cat: String) -> Array:
	_ensure_tables()
	if cat == "weapon":
		return _wp_cache.duplicate()
	if cat == "passive" or cat == "charm":
		return _cp_cache.duplicate()
	return []


static func _ensure_tables() -> void:
	if not _wp_cache.is_empty():
		return
	for row in WEAPON_RULES:
		var p := weapon_path(String(row[0]))
		_wp_cache.append(p)
		_w_by_path[p] = row
	for row in CHARM_RULES:
		var p := charm_path(String(row[0]))
		_cp_cache.append(p)
		_c_by_path[p] = row


func default_stats() -> Dictionary:
	var s := {}
	for k in STAT_KEYS:
		s[k] = 0
	s["boss_ids"] = []
	return s


# 初始化 / 老档无损迁移（version=1 幂等）。
func initialize(had_save: bool = false) -> void:
	_ensure_tables()
	var u = meta.get("unlocks")
	if u is Dictionary and int(u.get("version", 0)) == 1:
		_uw.clear()
		_uc.clear()
		for p in u.get("unlocked_weapons", []):
			_uw[String(p)] = true
		for p in u.get("unlocked_charms", []):
			_uc[String(p)] = true
		var st: Dictionary = default_stats()
		if u.get("stats") is Dictionary:
			for k in u["stats"].keys():
				st[k] = u["stats"][k]
		u["stats"] = st
		_ensure_starters_in_sets()
		_initialized = true
		_sync_sets_to_meta()
		return

	_uw.clear()
	_uc.clear()
	for id in STARTER_WEAPON_IDS:
		_uw[weapon_path(String(id))] = true
	for id in STARTER_CHARM_IDS:
		_uc[charm_path(String(id))] = true
	var stats: Dictionary = default_stats()
	if had_save:
		# 老档：既有 owned 中属于 30/32 池的全部并入，绝不回收；career.bosses 回填 unique_bosses。
		for p in meta.get("owned_weapons", []):
			var sp := String(p)
			if _w_by_path.has(sp):
				_uw[sp] = true
		for p in meta.get("owned_charms", []):
			var sp2 := String(p)
			if _c_by_path.has(sp2):
				_uc[sp2] = true
		var boss_ids: Array = []
		if meta.get("career") is Dictionary and (meta["career"] as Dictionary).get("bosses") is Array:
			for b in meta["career"]["bosses"]:
				if String(b) != "" and not boss_ids.has(String(b)):
					boss_ids.append(String(b))
		stats["boss_ids"] = boss_ids
		stats["unique_bosses"] = boss_ids.size()
	meta["unlocks"] = {
		"version": 1,
		"unlocked_weapons": _sorted_keys(_uw),
		"unlocked_charms": _sorted_keys(_uc),
		"stats": stats,
	}
	_initialized = true
	_sync_owned()
	_sync_sets_to_meta()


func _ensure_starters_in_sets() -> void:
	for id in STARTER_WEAPON_IDS:
		_uw[weapon_path(String(id))] = true
	for id in STARTER_CHARM_IDS:
		_uc[charm_path(String(id))] = true


func _ensure_init() -> void:
	if not _initialized:
		initialize(false)


func _sorted_keys(d: Dictionary) -> Array:
	var out: Array = d.keys()
	out.sort()
	return out


func _sync_sets_to_meta() -> void:
	if not (meta.get("unlocks") is Dictionary):
		return
	meta["unlocks"]["unlocked_weapons"] = _sorted_keys(_uw)
	meta["unlocks"]["unlocked_charms"] = _sorted_keys(_uc)


func _sync_owned() -> void:
	if not (meta.get("owned_weapons") is Array):
		meta["owned_weapons"] = []
	if not (meta.get("owned_charms") is Array):
		meta["owned_charms"] = []
	for p in _uw.keys():
		if not meta["owned_weapons"].has(p):
			meta["owned_weapons"].append(p)
	for p in _uc.keys():
		if not meta["owned_charms"].has(p):
			meta["owned_charms"].append(p)


func _stats() -> Dictionary:
	_ensure_init()
	return meta["unlocks"]["stats"]


func is_unlocked(kind: String, path: String) -> bool:
	_ensure_tables()
	var p := String(path)
	if kind != "weapon" and kind != "passive" and kind != "charm":
		return true
	if p.ends_with("_relic.tres"):
		return true
	_ensure_init()
	if kind == "weapon":
		return _uw.has(p)
	return _uc.has(p)


func is_loadout_allowed_path(kind: String, path: String) -> bool:
	if not is_unlocked(kind, path):
		return false
	if kind != "weapon":
		return true
	var res: Resource = load(String(path))
	if res == null:
		return false
	var r := String(res.get("rarity"))
	return r == "common" or r == "uncommon"


func lock_info(cat: String, path: String) -> Dictionary:
	_ensure_tables()
	var p := String(path)
	if p.ends_with("_relic.tres"):
		return {"unlocked": true, "loadout_allowed": true, "clue": "", "progress": "", "can_direct": false}
	var is_w := (cat == "weapon")
	var row = _w_by_path.get(p) if is_w else _c_by_path.get(p)
	if row == null:
		var u0 := is_unlocked(cat, p)
		return {"unlocked": u0, "loadout_allowed": is_loadout_allowed_path(cat, p),
			"clue": "", "progress": "", "can_direct": false}
	var u := is_unlocked(cat, p)
	var la := is_loadout_allowed_path(cat, p) if u else false
	return {
		"unlocked": u,
		"loadout_allowed": la,
		"clue": String(row[3]),
		"progress": "" if u else _progress_text(String(row[1])),
		"can_direct": false,
	}


func reset_run_state() -> void:
	session_unlocks.clear()
	last_unlocked.clear()
	_run_status_dmg = 0
	_run_act_elite.clear()
	_run_act_cleared.clear()
	_run_elite_boss_counted.clear()
	_final_clear_done = false


# ---- 统计上报入口（全部确定性，零 RNG）----

func on_battle_won(room = null) -> void:
	var r = room
	if r == null and _ctrl != null:
		r = _ctrl.get("current_room")
	if r == null:
		return
	var s := _stats()
	s["battles_won"] = int(s["battles_won"]) + 1
	var kind := String(r.get("kind"))
	var act := int(r.get("act"))
	if kind == "elite":
		s["elites_defeated"] = int(s["elites_defeated"]) + 1
		_run_act_elite[act] = true
	if kind == "boss":
		s["boss_kills"] = int(s["boss_kills"]) + 1
		if bool(r.get("final_boss")):
			on_final_cleared(false)
		else:
			var bids: Array = s.get("boss_ids", [])
			var bid := String(r.resource_path)
			if bid != "" and not bids.has(bid):
				bids.append(bid)
			s["boss_ids"] = bids
			s["unique_bosses"] = bids.size()
			if not bool(_run_act_cleared.get(act, false)):
				_run_act_cleared[act] = true
				if act == 1:
					s["act1_clears"] = int(s["act1_clears"]) + 1
				elif act == 2:
					s["act2_clears"] = int(s["act2_clears"]) + 1
					if _has_fire_loadout():
						s["fire_act2_clears"] = int(s["fire_act2_clears"]) + 1
				elif act == 3:
					s["act3_boss_clears"] = int(s["act3_boss_clears"]) + 1
			if bool(_run_act_elite.get(act, false)) and not bool(_run_elite_boss_counted.get(act, false)):
				_run_elite_boss_counted[act] = true
				s["elite_boss_clears"] = int(s["elite_boss_clears"]) + 1
	if String(r.get("element")) == "poison":
		s["poison_enemy_kills"] = int(s["poison_enemy_kills"]) + 1
	_evaluate_and_persist(true)


func _has_fire_loadout() -> bool:
	if _ctrl == null:
		return false
	for p in _ctrl.selected_loadout:
		var w = load(String(p))
		if w != null and String(w.get("element")) == "fire":
			return true
	return false


func on_final_cleared(save_now: bool = true) -> void:
	if _final_clear_done:
		return
	_final_clear_done = true
	var s := _stats()
	s["final_clears"] = int(s["final_clears"]) + 1
	_evaluate_and_persist(save_now)


func record_status_applied(st: String, layers: int) -> void:
	if layers <= 0:
		return
	var s := _stats()
	if st == "poison":
		s["poison_applied"] = int(s["poison_applied"]) + layers
	elif st == "burn":
		s["burn_applied"] = int(s["burn_applied"]) + layers
	elif st == "frost":
		s["frost_applied"] = int(s["frost_applied"]) + layers
	else:
		return
	_evaluate_and_persist(false)


func record_armor_break() -> void:
	var s := _stats()
	s["armor_breaks"] = int(s["armor_breaks"]) + 1
	_evaluate_and_persist(false)


func record_blocked(n: int) -> void:
	if n <= 0:
		return
	var s := _stats()
	s["total_blocked"] = int(s["total_blocked"]) + n
	_evaluate_and_persist(false)


func record_status_damage(dmg: int) -> void:
	if dmg <= 0:
		return
	_run_status_dmg += dmg
	var s := _stats()
	if _run_status_dmg > int(s["max_run_status_dmg"]):
		s["max_run_status_dmg"] = _run_status_dmg
	_evaluate_and_persist(false)


func on_turn_settled(acc: Dictionary) -> void:
	var hit := bool(acc.get("triple", false))
	for k in ["pattern_equipment", "pattern_skill", "pattern_signature", "pattern_anomaly"]:
		if String(acc.get(k, "")) != "":
			hit = true
	if not hit:
		var pm = acc.get("pattern_match")
		if pm is Dictionary and (pm as Dictionary).get("patterns", []) is Array \
				and not ((pm as Dictionary)["patterns"] as Array).is_empty():
			hit = true
	if not hit:
		return
	var s := _stats()
	s["triples_or_patterns"] = int(s["triples_or_patterns"]) + 1
	_evaluate_and_persist(false)


# 测试 / 外部直接注入统计后触发一次评估（纯逻辑可独立使用）。
func evaluate_now(save_now: bool = false) -> Array:
	return _evaluate_and_persist(save_now)


func _evaluate_and_persist(save_now: bool) -> Array:
	_ensure_init()
	last_unlocked = _evaluate()
	if last_unlocked.is_empty():
		if save_now:
			_save_meta()
		return last_unlocked
	_sync_sets_to_meta()
	_sync_owned()
	for p in last_unlocked:
		if not session_unlocks.has(p):
			session_unlocks.append(p)
	if _ctrl != null and _ctrl.get("hud") != null:
		for p in last_unlocked:
			_ctrl.hud._log("🔓 新解锁：%s" % String(p).get_file().get_basename())
	_save_meta()
	return last_unlocked


func _save_meta() -> void:
	if _meta_store != null and is_instance_valid(_meta_store):
		_meta_store.save_meta()


func _evaluate() -> Array:
	var out: Array = []
	for row in WEAPON_RULES:
		var p := weapon_path(String(row[0]))
		if not _uw.has(p) and _cond_met(String(row[1])):
			_uw[p] = true
			out.append(p)
	for row in CHARM_RULES:
		var p2 := charm_path(String(row[0]))
		if not _uc.has(p2) and _cond_met(String(row[1])):
			_uc[p2] = true
			out.append(p2)
	return out


func _cond_met(rule_id: String) -> bool:
	var s := _stats()
	match rule_id:
		"starter":
			return true
		"battles3":
			return int(s["battles_won"]) >= 3
		"battles2":
			return int(s["battles_won"]) >= 2
		"poison10":
			return int(s["poison_applied"]) >= 10 or int(s["poison_enemy_kills"]) >= 1
		"triple1":
			return int(s["triples_or_patterns"]) >= 1
		"elite1":
			return int(s["elites_defeated"]) >= 1
		"elite2":
			return int(s["elites_defeated"]) >= 2
		"elite3":
			return int(s["elites_defeated"]) >= 3
		"elite4":
			return int(s["elites_defeated"]) >= 4
		"elite6":
			return int(s["elites_defeated"]) >= 6
		"break1":
			return int(s["armor_breaks"]) >= 1
		"block40":
			return int(s["total_blocked"]) >= 40
		"act1":
			return int(s["act1_clears"]) >= 1
		"act1_b5":
			return int(s["act1_clears"]) >= 1 and int(s["battles_won"]) >= 5
		"act2":
			return int(s["act2_clears"]) >= 1
		"act2x2_fire":
			return int(s["act2_clears"]) >= 2 or int(s["fire_act2_clears"]) >= 1
		"sdmg40":
			return int(s["max_run_status_dmg"]) >= 40
		"boss2":
			return int(s["unique_bosses"]) >= 2
		"boss4":
			return int(s["unique_bosses"]) >= 4
		"burn_boss":
			return int(s["burn_applied"]) >= 10 and int(s["boss_kills"]) >= 1
		"frost_boss":
			return int(s["frost_applied"]) >= 10 and int(s["boss_kills"]) >= 1
		"elite_boss":
			return int(s["elite_boss_clears"]) >= 1
		"act3boss":
			return int(s["act3_boss_clears"]) >= 1
		"final":
			return int(s["final_clears"]) >= 1
	return false


func _progress_text(rule_id: String) -> String:
	var s := _stats()
	match rule_id:
		"battles3":
			return "%d/3" % mini(int(s["battles_won"]), 3)
		"battles2":
			return "%d/2" % mini(int(s["battles_won"]), 2)
		"poison10":
			return "%d/10 · 毒怪 %d/1" % [mini(int(s["poison_applied"]), 10), mini(int(s["poison_enemy_kills"]), 1)]
		"triple1":
			return "%d/1" % mini(int(s["triples_or_patterns"]), 1)
		"elite1":
			return "%d/1" % mini(int(s["elites_defeated"]), 1)
		"elite2":
			return "%d/2" % mini(int(s["elites_defeated"]), 2)
		"elite3":
			return "%d/3" % mini(int(s["elites_defeated"]), 3)
		"elite4":
			return "%d/4" % mini(int(s["elites_defeated"]), 4)
		"elite6":
			return "%d/6" % mini(int(s["elites_defeated"]), 6)
		"break1":
			return "%d/1" % mini(int(s["armor_breaks"]), 1)
		"block40":
			return "%d/40" % mini(int(s["total_blocked"]), 40)
		"act1", "act2", "elite_boss", "act3boss", "final":
			return "0/1"
		"act1_b5":
			return "ACT1 %d/1 · 战斗 %d/5" % [mini(int(s["act1_clears"]), 1), mini(int(s["battles_won"]), 5)]
		"act2x2_fire":
			return "%d/2 · 火系 %d/1" % [mini(int(s["act2_clears"]), 2), mini(int(s["fire_act2_clears"]), 1)]
		"sdmg40":
			return "%d/40" % mini(int(s["max_run_status_dmg"]), 40)
		"boss2":
			return "%d/2" % mini(int(s["unique_bosses"]), 2)
		"boss4":
			return "%d/4" % mini(int(s["unique_bosses"]), 4)
		"burn_boss":
			return "灼烧 %d/10 · Boss %d/1" % [mini(int(s["burn_applied"]), 10), mini(int(s["boss_kills"]), 1)]
		"frost_boss":
			return "霜冻 %d/10 · Boss %d/1" % [mini(int(s["frost_applied"]), 10), mini(int(s["boss_kills"]), 1)]
	return ""
