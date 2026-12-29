extends Node

# ============================================================================
# 阶段6 · A+B 组：30 把武器固定场景 + 435 两槽组合矩阵（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/stage6_weapon_matrix_test.tscn
#
# A：正式池 30 把逐把进固定战斗场景（寒鳞蝠、固定种子、固定搭档），
#    记录击杀回合/承伤/伤害构成；断言每把武器自己的符号真的在转、
#    每次武器符号出现都产生对应来源的伤害或护盾（按 source_dmg/source_shield 归属，
#    不吃搭档打的输出）。
# B1：全部 435 无序两两组合做纯逻辑牌谱解析（W + 签名 + T + U 可触发性），
#     不跑完整战斗；输出组合→牌谱矩阵摘要，断言无非法规则、无永不可达（SIG02 除外）。
# B2：分层抽样 60 组（15 个族对 × 4 组）做真实战斗，断言能打完、不卡死。
# 本测试只验证，不改任何数值/内容。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const WEAPON_DIR := "res://resources/weapon_templates/"
const SKILL_DIR := "res://resources/skills/"
const ROOM_BAT := "res://resources/rooms/frost_bat.tres"

const A_SEED := 20261115
const A_ENEMY_HP := 240          # 固定场景：寒鳞蝠 HP ×3，保证多回合且读数稳定
const A_MAX_TURNS := 40
const B2_MAX_TURNS := 40
const PARTNER := WEAPON_DIR + "iron_sword.tres"
const PARTNER_ALT := WEAPON_DIR + "flintlock.tres"   # 被测武器就是 iron_sword 时的替身

const POOL := [
	{"id": "acolyte_blade", "rarity": "common"},
	{"id": "cinder_saber", "rarity": "common"},
	{"id": "executioner_axe", "rarity": "common"},
	{"id": "flintlock", "rarity": "common"},
	{"id": "frost_dagger", "rarity": "common"},
	{"id": "gloom_saber", "rarity": "common"},
	{"id": "iron_sword", "rarity": "common"},
	{"id": "mace", "rarity": "common"},
	{"id": "plague_reaper", "rarity": "rare"},
	{"id": "venom_sickle", "rarity": "common"},
	{"id": "abyss_staff", "rarity": "uncommon"},
	{"id": "battle_axe", "rarity": "uncommon"},
	{"id": "cinder_cleaver", "rarity": "uncommon"},
	{"id": "dawn_bow", "rarity": "uncommon"},
	{"id": "frozen_spear", "rarity": "uncommon"},
	{"id": "miasma_staff", "rarity": "uncommon"},
	{"id": "poison_dagger", "rarity": "uncommon"},
	{"id": "shadow_dagger", "rarity": "uncommon"},
	{"id": "eclipse_blade", "rarity": "epic"},
	{"id": "fire_sword", "rarity": "rare"},
	{"id": "holy_sword", "rarity": "rare"},
	{"id": "ice_gun", "rarity": "rare"},
	{"id": "ice_staff", "rarity": "rare"},
	{"id": "night_scythe", "rarity": "rare"},
	{"id": "venom_queen", "rarity": "epic"},
	{"id": "absolute_zero", "rarity": "epic"},
	{"id": "flame_staff", "rarity": "epic"},
	{"id": "glacier_greatsword", "rarity": "common"},
	{"id": "inferno_axe", "rarity": "rare"},
	{"id": "sunforged_blade", "rarity": "epic"},
]

const RULE_KEYS := ["all", "same_symbol_min", "same_symbol_cross_source",
	"min_distinct_sources", "min_weapon_rarity", "enemy_status_min"]
const COND_KEYS := ["sym", "element", "any", "source", "source_kind", "kind", "kinds",
	"source_element", "skill_role", "symbol_category"]
const SOURCE_KINDS := ["weapon", "skill"]
const LEGAL_RARITY := ["common", "uncommon", "rare", "epic"]

var _duel
var _checks := 0
var _fails := 0
var _weapon_cache := {}


func _ready() -> void:
	seed(A_SEED)
	await _run()


func _run() -> void:
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		_finish()
		return
	await _test_a_weapons()
	_test_b_rules()
	_test_b_matrix()
	await _test_b_sampled_battles()
	_finish()


func _boot():
	var duel = load("res://scenes/duel/duel.tscn").instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	duel.reel_system._timer.stop()
	return duel


func _equip(weapons: Array, skills: Array = []) -> void:
	_duel.selected_skills.clear()
	for sk in skills:
		_duel.selected_skills.append(String(sk))
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_charms.clear()
	_duel._confirm_loadout()
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	if _duel._synergy_system != null:
		_duel._synergy_system.refresh()


# ---------------------------------------------------------------------------
# A：30 把固定战斗场景
# ---------------------------------------------------------------------------
func _test_a_weapons() -> void:
	print("=== A 30 把武器固定场景（寒鳞蝠 HP×3、种子 %d、搭档固定）===" % A_SEED)
	var covered := 0
	for row in POOL:
		var wid := String(row["id"])
		var path := WEAPON_DIR + wid + ".tres"
		var wd = load(path)
		_check(wd != null, "A %s 资源加载" % wid)
		if wd == null:
			continue
		_check(String(wd.rarity) == String(row["rarity"]),
			"A %s 稀有度口径 %s" % [wid, String(wd.rarity)])
		var partner := PARTNER if wid != "iron_sword" else PARTNER_ALT
		_equip([path, partner], [])
		# confirm_loadout → full_reset 会 _build_run() 重建 ROOMS（25 房随机），
		# 因此固定场景必须在其后再钉一次寒鳞蝠并重开第 0 房。
		# DuelController.ROOMS 是 Array[RoomData]，不能用无类型数组整体赋值。
		_duel.ROOMS.assign([load(ROOM_BAT)])
		_duel.room_index = 0
		_duel._start_room(0)
		await get_tree().process_frame
		# 符号入池：真实带子里必须出现该武器的来源格
		_duel.reel_system.build_strips()
		var src_ok := false
		for strip in _duel.reel_system.reel_strips:
			for cell in (strip as Array):
				if cell is Array and cell.size() > 2 and String(cell[2]) == wid:
					src_ok = true
					break
			if src_ok:
				break
		_check(src_ok, "A %s 符号进入转轮带" % wid)
		_duel.enemy_hp = A_ENEMY_HP
		_duel.enemy_hp_max = A_ENEMY_HP
		_duel.enemy_element = "ice"
		_duel.enemy_armor = 0
		_duel.enemy_armor_max = 0
		_duel.player_hp = 999999
		_duel.player_hp_max = 999999
		_duel.player_shield = 0
		_duel.game_state = DuelController.FlowState.PLAYING
		_duel.turn_resolved = false
		_duel._busy = false
		var r: Dictionary = await _fight_one(wid, A_MAX_TURNS)
		covered += 1
		var turns := int(r["turns"])
		var kill := int(r["kill_turn"])
		var own_total := float(r["own_dmg"]) + float(r["own_shield"]) + float(r["own_heal"])
		_check(kill > 0, "A %s 战斗打完（击杀回合 %d / %d）" % [wid, kill, turns])
		_check(own_total > 0.0, "A %s 自身符号产生有效伤害/护盾（%.1f）" % [wid, own_total])
		_check(int(r["attr_miss"]) == 0,
			"A %s 武器符号出现即归属产出（失配 %d 次）" % [wid, int(r["attr_miss"])])
		_check(not bool(r["hung"]), "A %s 回合流程无卡死" % wid)
		print("STAGE6|A|%s|%s|turns=%d|kill=%d|own_dmg=%.0f|own_shield=%.0f|own_heal=%.0f|own_turns=%d|taken=%d|attr_miss=%d" % [
			wid, String(row["rarity"]), turns, kill, float(r["own_dmg"]),
			float(r["own_shield"]), float(r["own_heal"]), int(r["own_turns"]),
			int(r["taken"]), int(r["attr_miss"])])
	_check(covered == 30 and POOL.size() == 30, "A2 30 把全部覆盖、无跳过（%d）" % covered)


func _fight_one(wid: String, max_turns: int) -> Dictionary:
	var out := {"turns": 0, "kill_turn": -1, "own_dmg": 0.0, "own_shield": 0.0,
		"own_heal": 0.0, "own_turns": 0, "taken": 0, "attr_miss": 0, "hung": false}
	var hp_before := int(_duel.player_hp)
	for t in range(max_turns):
		var start_turn := int(_duel.turn_count)
		_duel.turn_flow.on_spin_pressed()
		var settled: bool = await _simulate_spin(start_turn)
		out["turns"] = int(out["turns"]) + 1
		if not settled:
			out["hung"] = true
			break
		var acc: Dictionary = _duel.last_settlement_acc
		var sd: Dictionary = acc.get("source_dmg", {})
		var ss: Dictionary = acc.get("source_shield", {})
		var sh: Dictionary = acc.get("source_heal", {})
		var d := float(sd.get(wid, 0.0))
		var s := float(ss.get(wid, 0.0))
		var h := float(sh.get(wid, 0.0))
		out["own_dmg"] = float(out["own_dmg"]) + d
		out["own_shield"] = float(out["own_shield"]) + s
		out["own_heal"] = float(out["own_heal"]) + h
		if d + s + h > 0.0:
			out["own_turns"] = int(out["own_turns"]) + 1
		out["taken"] = int(out["taken"]) + maxi(0, hp_before - int(_duel.player_hp))
		hp_before = int(_duel.player_hp)
		if _weapon_symbol_on_grid(wid) and d + s + h <= 0.0:
			out["attr_miss"] = int(out["attr_miss"]) + 1
		if int(_duel.enemy_hp) <= 0:
			out["kill_turn"] = int(out["turns"])
			break
		if int(_duel.player_hp) <= 0:
			break
	return out


# 该武器的伤害/护盾/治疗符号是否出现本回合盘面（只认自己的来源格）。
func _weapon_symbol_on_grid(wid: String) -> bool:
	if _duel.grid_src.size() < 3:
		return false
	for r in range(3):
		if _duel.grid_src[r].is_empty():
			continue
		if String(_duel.grid_src[r][0]) != wid:
			continue
		var sym = _duel.grid[r][0]
		if sym == null:
			continue
		var k := String(sym.kind)
		if k in ["damage", "special", "shield", "heal"]:
			return true
	return false


# 等待一整回合（旋转→结算→敌人行动→下回合预告）收口。
# 非击杀回合：on_spin_pressed 末尾会 begin_player_turn() 把 turn_resolved 置回 false，
# 所以不能用 turn_resolved 当完成标志；改用 _busy 归位 + turn_count 前进。
# 击杀/和解/战败：game_state 离开 PLAYING，等 _busy 归位即可。
func _simulate_spin(start_turn: int) -> bool:
	for i in range(3):
		await get_tree().process_frame
		await get_tree().process_frame
		if not is_instance_valid(_duel.reel_system):
			return false
		_duel.reel_system.stop_next_reel(false)
		await get_tree().process_frame
	for i in range(1200):
		if not bool(_duel._busy):
			if _duel.game_state != DuelController.FlowState.PLAYING:
				return true
			if int(_duel.turn_count) > start_turn:
				return true
		await get_tree().process_frame
	return false


# ---------------------------------------------------------------------------
# B1：规则静态校验 + 435 组合矩阵（纯逻辑）
# ---------------------------------------------------------------------------
func _test_b_rules() -> void:
	print("=== B1 牌谱规则静态校验 ===")
	var n := 0
	for p in _duel._pattern_system.all_patterns():
		if bool(p.get("archived")) or String(p.track) == "retired":
			continue
		n += 1
		_check(String(p.id) != "", "B1 牌谱 id 非空")
		_check(String(p.track) != "", "B1 %s 轨道非空" % String(p.id))
		var rule: Dictionary = p.match_rule
		for k in rule.keys():
			_check(RULE_KEYS.has(String(k)), "B1 %s 规则键合法 %s" % [String(p.id), String(k)])
		var conds: Array = rule.get("all", [])
		# SIG02（s02_frostfire_dual）是已知死资源：base_pattern_id 为空、条件只有 2 条，
		# 保留在资源里但不参与「每条牌谱 3 条件」口径（阶段6 挂账，不新建签名）。
		var dead_sig := String(p.track) == "signature" and String(p.get("base_pattern_id")) == ""
		if dead_sig:
			_check(conds.size() >= 1, "B1 %s 死资源条件非空（%d）" % [String(p.id), conds.size()])
		else:
			_check(conds.size() == 3, "B1 %s 条件数为 3（%d）" % [String(p.id), conds.size()])
		var top_rar := String(rule.get("min_weapon_rarity", ""))
		_check(top_rar == "" or LEGAL_RARITY.has(top_rar),
			"B1 %s min_weapon_rarity 合法 %s" % [String(p.id), top_rar])
		for c in conds:
			var cond: Dictionary = c
			for k in cond.keys():
				_check(COND_KEYS.has(String(k)),
					"B1 %s 条件键合法 %s" % [String(p.id), String(k)])
			_check(not (cond.has("kind") and cond.has("kinds")),
				"B1 %s 条件不同时写 kind/kinds" % String(p.id))
			if cond.has("kinds"):
				_check(cond["kinds"] is Array and not (cond["kinds"] as Array).is_empty(),
					"B1 %s kinds 非空数组" % String(p.id))
			if cond.has("sym"):
				_check(ResourceLoader.exists(String(cond["sym"])),
					"B1 %s 精确符号资源存在 %s" % [String(p.id), String(cond["sym"]).get_file()])
			if cond.has("source_kind"):
				_check(SOURCE_KINDS.has(String(cond["source_kind"])),
					"B1 %s source_kind 合法 %s" % [String(p.id), String(cond["source_kind"])])
			if cond.has("source") and String(cond["source"]).begins_with("skill:"):
				var sid := String(cond["source"]).substr(6)
				_check(ResourceLoader.exists(SKILL_DIR + sid + ".tres"),
					"B1 %s 源技能存在 %s" % [String(p.id), sid])
	print("STAGE6|B1|RULES|patterns=%d|static=ok" % n)
	_check(n == 20, "B1 活跃牌谱注册数量符合 Sprint 2A 收口规模 20（实测 %d，旧阈值 >=30 为 S2A 前口径）" % n)


func _weapon_info(id: String) -> Dictionary:
	if _weapon_cache.has(id):
		return _weapon_cache[id]
	var path := WEAPON_DIR + id + ".tres"
	var wd = load(path)
	var syms: Array = []
	if wd != null:
		for sw in (wd.symbols as Array):
			if sw == null or sw.symbol == null:
				continue
			syms.append({
				"path": String(sw.symbol.resource_path),
				"kind": String(sw.symbol.kind),
				"elem": String(sw.symbol.element),
				"cat": String(sw.symbol.symbol_category),
			})
	var fams: Array = []
	if wd != null and wd.family_tags is Array:
		for t in wd.family_tags:
			fams.append(String(t))
	var info := {
		"id": id, "path": path,
		"rarity": String(wd.rarity) if wd != null else "",
		"element": String(wd.element) if wd != null else "none",
		"family_tags": fams, "symbols": syms,
	}
	_weapon_cache[id] = info
	return info


func _tag_of(path: String) -> Array:
	var out: Array = []
	var res = load(path)
	if res == null:
		return out
	var fam = res.get("family_tags")
	if fam is Array:
		for t in fam:
			out.append(String(t))
			out.append("family:" + String(t))
	var e = res.get("element")
	if e != null and String(e) != "":
		out.append("element:" + String(e))
	return out


func _weapon_cards(a: Dictionary, b: Dictionary) -> Array:
	var out: Array = []
	var rarities := [String(a["rarity"]), String(b["rarity"])]
	for info in [a, b]:
		for s in (info["symbols"] as Array):
			var sym := {
				"kind": String(s["kind"]), "resource_path": String(s["path"]),
				"symbol_category": String(s["cat"]), "element": String(s["elem"]),
				"base": 1.0,
			}
			out.append({
				"sym": sym, "element": String(s["elem"]), "source": String(info["id"]),
				"source_path": String(info["path"]), "source_kind": "weapon",
				"source_element": String(info["element"]), "skill_role": "",
				"weapon_rarity": String(info["rarity"]),
				"equipped_weapon_rarities": rarities.duplicate(),
				"valid": true,
			})
	return out


func _skill_card(skill_path: String) -> Dictionary:
	var sd = load(skill_path)
	if sd == null or sd.symbol == null:
		return {}
	var sym = sd.symbol
	var role := ""
	var b := String(sym.buff_effect)
	var k := String(sym.kind)
	if b == "power" or b == "damage_mult":
		role = "power"
	elif k == "shield" or b == "shield":
		role = "shield"
	elif k == "heal" or b == "regen":
		role = "heal"
	return {
		"sym": sym, "element": String(sym.element),
		"source": "skill:" + skill_path.get_file().get_basename(),
		"source_kind": "skill", "source_element": String(sym.element),
		"skill_role": role, "weapon_rarity": "",
		"equipped_weapon_rarities": [], "valid": true,
	}


func _role_skill(role: String) -> String:
	var dir := DirAccess.open(SKILL_DIR)
	if dir == null:
		return ""
	var files: Array = dir.get_files()
	files.sort()
	for f in files:
		if not String(f).ends_with(".tres"):
			continue
		var card := _skill_card(SKILL_DIR + String(f))
		if not card.is_empty() and String(card.get("skill_role", "")) == role:
			return SKILL_DIR + String(f)
	return ""


func _hands3(cells: Array) -> Array:
	var out: Array = []
	var n := cells.size()
	for i in range(n):
		for j in range(n):
			for k in range(n):
				out.append([cells[i], cells[j], cells[k]])
	return out


func _hands_skill(skill_card: Dictionary, cells: Array) -> Array:
	var out: Array = []
	if skill_card.is_empty():
		return out
	var n := cells.size()
	for i in range(n):
		for j in range(n):
			out.append([skill_card, cells[i], cells[j]])
	return out


func _any_solves(hands: Array, rule: Dictionary, allow_invalid: bool = false,
		enemy_status: Dictionary = {}) -> bool:
	for h in hands:
		if MATCHER.solve_rule(h, rule, allow_invalid, enemy_status):
			return true
	return false


# 纯逻辑可达性只回答「牌型能不能凑出」：对声明了 enemy_status_min 的签名，
# 传入一个恰好满足门槛的快照（状态条件在真实战斗里由玩家/毒层提供）。
func _status_snapshot_for(rule: Dictionary) -> Dictionary:
	var need: Dictionary = rule.get("enemy_status_min", {})
	var snap := {}
	for st in need.keys():
		snap[String(st)] = int(need[st])
	return snap


func _test_b_matrix() -> void:
	print("=== B1 435 组合矩阵（纯逻辑解析，不跑战斗）===")
	var infos: Array = []
	for row in POOL:
		infos.append(_weapon_info(String(row["id"])))
	var all_patterns: Array = _duel._pattern_system.all_patterns()
	var pat_counts := {}
	var track_of := {}
	var dead_ids: Array[String] = []
	for p in all_patterns:
		if bool(p.get("archived")) or String(p.track) == "retired":
			continue
		# 死签名（base_pattern_id 为空）资源保留但不计入保证/矩阵。
		if String(p.track) == "signature" and String(p.get("base_pattern_id")) == "":
			dead_ids.append(String(p.id))
			continue
		# U 是异常格/技能格组合，武器两两网格解析不到，单独由 _test_b_u_reach 验证。
		if String(p.track) == "anomaly":
			continue
		pat_counts[String(p.id)] = 0
		track_of[String(p.id)] = String(p.track)
	var pairs := 0
	var family_rows := {}
	var illegal_unlock := 0
	for i in range(infos.size()):
		for j in range(i + 1, infos.size()):
			pairs += 1
			var a: Dictionary = infos[i]
			var b: Dictionary = infos[j]
			var loadout := [String(a["path"]), String(b["path"])]
			var cells := _weapon_cards(a, b)
			if cells.is_empty():
				_check(false, "B1 %s+%s 无符号可解析" % [String(a["id"]), String(b["id"])])
				continue
			var hands3 := _hands3(cells)
			var unlocked: Array = _duel._pattern_system.unlocked_patterns(loadout, Callable(self, "_tag_of"))
			var unlocked_ids := {}
			for p in unlocked:
				unlocked_ids[String(p.id)] = true
			var matched_here: Array[String] = []
			for p in all_patterns:
				if bool(p.get("archived")):
					continue
				var pid := String(p.id)
				var track := String(p.track)
				if track == "anomaly":
					continue   # U 单独解析（需要异常格/技能格）
				var can := false
				if track == "signature":
					var key_ok := false
					for kp in (p.key_paths as Array):
						if loadout.has(String(kp)):
							key_ok = true
							break
					if not key_ok:
						continue
					can = _any_solves(hands3, p.match_rule, false,
						_status_snapshot_for(p.match_rule))
				elif track == "skill_support":
					var scards := _t_skill_cards(p.match_rule)
					for sc in scards:
						if can:
							break
						if _any_solves(_hands_skill(sc, cells), p.match_rule):
							can = true
				else:
					if not unlocked_ids.has(pid):
						# 条件可被该组合凑出、但解锁口径不成立：运行时不会触发，
						# 只统计为「未解锁却可凑」的提示，不计入可达。
						if _any_solves(hands3, p.match_rule):
							illegal_unlock += 1
						continue
					can = _any_solves(hands3, p.match_rule)
				if can:
					matched_here.append(pid)
					pat_counts[pid] = int(pat_counts.get(pid, 0)) + 1
					if not unlocked_ids.has(pid):
						illegal_unlock += 1
			var fam_a := String(a["element"])
			var fam_b := String(b["element"])
			var fkey := (fam_a + "×" + fam_b) if fam_a <= fam_b else (fam_b + "×" + fam_a)
			family_rows[fkey] = int(family_rows.get(fkey, 0)) + matched_here.size()
	_check(pairs == 435, "B1 无序两两组合恰 435（实际 %d）" % pairs)
	# 永不可达：除已 retired 的历史资源外，每条注册牌谱至少要有一个组合能触发
	for pid in pat_counts.keys():
		var c := int(pat_counts[pid])
		_check(c > 0, "B1 %s 至少一个组合可达（%d）" % [String(pid), c])
	_check(dead_ids.is_empty(),
		"B1 无缺 base_pattern_id 的签名死资源（SIG02 已 retired；%s）" % str(dead_ids))
	# 「条件可凑但组合未解锁」只作提示；运行时 resolver 只在解锁集里选，不会真触发。
	if illegal_unlock > 0:
		print("STAGE6|B1|NOTE|未解锁却可凑=%d（运行时被解锁集过滤，不计可达）" % illegal_unlock)
	# B3：两把武器同时装备不得触发未携带专属武器的签名
	var sig_illegal := 0
	for i in range(infos.size()):
		for j in range(i + 1, infos.size()):
			var loadout2 := [String(infos[i]["path"]), String(infos[j]["path"])]
			var cells2 := _weapon_cards(infos[i], infos[j])
			var hands2 := _hands3(cells2)
			for p in all_patterns:
				if bool(p.get("archived")) or String(p.track) != "signature":
					continue
				if String(p.get("base_pattern_id")) == "":
					continue
				var key_ok2 := false
				for kp in (p.key_paths as Array):
					if loadout2.has(String(kp)):
						key_ok2 = true
						break
				if key_ok2:
					continue
				var snap2 := _status_snapshot_for(p.match_rule)
				for h in hands2:
					if not MATCHER.solve_rule(h, p.match_rule, false, snap2):
						continue
					var got = _duel._pattern_system.find_signature(
						String(p.get("base_pattern_id")), loadout2, h, snap2)
					if got != null and String(got.id) == String(p.id):
						sig_illegal += 1
						break
	_check(sig_illegal == 0, "B3 未携带专属武器时不触发该签名（违规 %d）" % sig_illegal)
	# U01–U05：异常格/技能格可触发性（纯逻辑，逐组合验证至少一条可达）
	_test_b_u_reach(infos)
	# 组合→牌谱矩阵摘要
	for pid in pat_counts.keys():
		print("STAGE6|B1|pat|%s|%s|pairs=%d" % [String(pid), String(track_of[pid]), int(pat_counts[pid])])
	var fkeys: Array = family_rows.keys()
	fkeys.sort()
	for fk in fkeys:
		print("STAGE6|B1|family|%s|matches=%d" % [String(fk), int(family_rows[fk])])
	print("STAGE6|B1|SUMMARY|pairs=%d|patterns=%d|dead=%s" % [
		pairs, pat_counts.size(), str(dead_ids)])


# T 类牌谱：按条件里出现的 skill:<id> 取真实技能卡；T01–T03 按 role 取代表技能。
func _t_skill_cards(rule: Dictionary) -> Array:
	var out: Array = []
	var roles := []
	var ids := []
	for c in (rule.get("all", []) as Array):
		var cond: Dictionary = c
		if not cond.has("source_kind") or String(cond["source_kind"]) != "skill":
			continue
		if cond.has("source") and String(cond["source"]).begins_with("skill:"):
			ids.append(String(cond["source"]).substr(6))
		if cond.has("skill_role"):
			roles.append(String(cond["skill_role"]))
	for sid in ids:
		var card := _skill_card(SKILL_DIR + sid + ".tres")
		if not card.is_empty():
			out.append(card)
	for role in roles:
		var sp := _role_skill(String(role))
		if sp != "":
			var card2 := _skill_card(sp)
			if not card2.is_empty():
				out.append(card2)
	return out


# U 类：真实可达（异常格由普通房 MISS / 敌方废铁注入、技能来自技能槽）。
func _test_b_u_reach(infos: Array) -> void:
	var shield_skill := _role_skill("shield")
	var attack_skill := SKILL_DIR + "magic_bolt.tres"
	var gold := _anomaly_card("gold")
	var miss := _anomaly_card("miss")
	var trash := _anomaly_card("trash")
	var u01 = _duel._pattern_system.get_pattern("U01")
	var u02 = _duel._pattern_system.get_pattern("U02")
	var u03 = _duel._pattern_system.get_pattern("U03")
	var u04 = _duel._pattern_system.get_pattern("U04")
	var u05 = _duel._pattern_system.get_pattern("U05")
	var counts := {"U01": 0, "U02": 0, "U03": 0, "U04": 0, "U05": 0}
	for i in range(infos.size()):
		for j in range(i + 1, infos.size()):
			var cells := _weapon_cards(infos[i], infos[j])
			var sc := _skill_card(shield_skill)
			var ac := _skill_card(attack_skill)
			var ok01 := false
			var ok02 := false
			var ok03 := false
			for c in cells:
				var cd: Dictionary = c
				var symd: Dictionary = cd["sym"]
				if not ok01 and String(symd["kind"]) == "damage" \
						and MATCHER.solve_rule([gold, gold, c], u01.match_rule, true):
					ok01 = true
				if not ok02 and not sc.is_empty() \
						and MATCHER.solve_rule([miss, sc, c], u02.match_rule, true):
					ok02 = true
				if not ok03 and not sc.is_empty() \
						and MATCHER.solve_rule([trash, sc, c], u03.match_rule, true):
					ok03 = true
			if ok01:
				counts["U01"] = int(counts["U01"]) + 1
			if ok02:
				counts["U02"] = int(counts["U02"]) + 1
			if ok03:
				counts["U03"] = int(counts["U03"]) + 1
			if MATCHER.solve_rule([miss, trash, gold], u04.match_rule, true):
				counts["U04"] = int(counts["U04"]) + 1
			if not ac.is_empty() and MATCHER.solve_rule([miss, miss, ac], u05.match_rule, true):
				counts["U05"] = int(counts["U05"]) + 1
	for uid in counts.keys():
		print("STAGE6|B1|U|%s|pairs=%d" % [String(uid), int(counts[uid])])
		_check(int(counts[uid]) > 0, "B1 %s 至少一个组合可触发（%d）" % [String(uid), int(counts[uid])])


func _anomaly_card(kind: String) -> Dictionary:
	var path := "res://resources/symbols/" + kind + ".tres"
	var sym = load(path)
	return {
		"sym": sym, "element": "none", "source": "", "source_kind": "resource",
		"source_element": "none", "skill_role": "", "weapon_rarity": "",
		"equipped_weapon_rarities": [], "valid": true,
	}


# ---------------------------------------------------------------------------
# B2：分层抽样 60 组真实战斗
# ---------------------------------------------------------------------------
func _test_b_sampled_battles() -> void:
	print("=== B2 分层抽样 60 组真实战斗（6 族两两交叉 × 4）===")
	var infos: Array = []
	for row in POOL:
		infos.append(_weapon_info(String(row["id"])))
	var groups := {}
	var order: Array = []
	for i in range(infos.size()):
		for j in range(i + 1, infos.size()):
			var fa := String(infos[i]["element"])
			var fb := String(infos[j]["element"])
			if fa == fb:
				continue   # 分层抽样只取 6 族两两交叉的 15 个族对
			var key := (fa + "×" + fb) if fa <= fb else (fb + "×" + fa)
			if not groups.has(key):
				groups[key] = []
				order.append(key)
			(groups[key] as Array).append([i, j])
	order.sort()
	var picked: Array = []
	for key in order:
		var arr: Array = groups[key]
		for t in range(mini(4, arr.size())):
			picked.append(arr[t])
	_check(order.size() == 15, "B2 族对覆盖 15 个（%d）" % order.size())
	_check(picked.size() == 60, "B2 抽样恰 60 组（%d）" % picked.size())
	var won := 0
	var hung := 0
	for e in picked:
		var a: Dictionary = infos[int(e[0])]
		var b: Dictionary = infos[int(e[1])]
		_equip([String(a["path"]), String(b["path"])], [])
		# 与 A 同一固定场景：full_reset 重建 ROOMS 后再钉寒鳞蝠、重开第 0 房。
		_duel.ROOMS.assign([load(ROOM_BAT)])
		_duel.room_index = 0
		_duel._start_room(0)
		await get_tree().process_frame
		_duel.enemy_hp = A_ENEMY_HP
		_duel.enemy_hp_max = A_ENEMY_HP
		_duel.enemy_element = "ice"
		_duel.enemy_armor = 0
		_duel.enemy_armor_max = 0
		_duel.player_hp = 999999
		_duel.player_hp_max = 999999
		_duel.player_shield = 0
		_duel.game_state = DuelController.FlowState.PLAYING
		_duel.turn_resolved = false
		_duel._busy = false
		var r: Dictionary = await _fight_one(String(a["id"]), B2_MAX_TURNS)
		if bool(r["hung"]):
			hung += 1
		if int(r["kill_turn"]) > 0:
			won += 1
		print("STAGE6|B2|%s+%s|turns=%d|kill=%d|hung=%s" % [
			String(a["id"]), String(b["id"]), int(r["turns"]), int(r["kill_turn"]),
			str(bool(r["hung"]))])
	_check(won == picked.size(), "B2 抽样 %d 组全部能打完（胜 %d）" % [picked.size(), won])
	_check(hung == 0, "B2 无卡死（%d）" % hung)


func _finish() -> void:
	print("---")
	print("STAGE6|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("STAGE6|FAIL|" + what)
