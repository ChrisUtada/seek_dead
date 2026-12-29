extends SceneTree

# P1-A 冒烟基建 · L1 内容与数学 lint（纯静态层，最快、完全确定）
# 运行：Godot --headless --fixed-fps 60 --path <项目> --script res://tests/smoke_lint.gd
# 覆盖：资源全量可加载、目录规模下限、克制矩阵、意图分档表、BalanceConfig 关键字段、BattleMath 纯函数。
# ⚠ 本脚本必须可在 --script 模式编译：禁止引用 DuelController（其依赖链含 SaveSystem autoload，
# 在 --script 模式下不注册会导致编译失败）——BalanceConfig 直接 load 资源。

var _fails := 0
var _checks := 0


func _initialize() -> void:
	seed(1)
	_check_dirs()
	_check_weapon_content()
	_check_items()
	_check_elements()
	_check_intents()
	_check_intent_cycles()
	_check_monster_rules()
	_check_balance()
	_check_battle_math()
	print("---")
	print("PASSED %d / FAILED %d" % [_checks - _fails, _fails])
	quit(1 if _fails > 0 else 0)


func _check_dirs() -> void:
	var minimums := {
		"res://resources/weapon_templates": 24,
		"res://resources/charms": 45,
		"res://resources/skills": 17,
		"res://resources/consumables": 25,
		"res://resources/rooms": 61,
		"res://resources/archetypes": 15,
		"res://resources/intents": 6,
		"res://resources/statuses": 4,
		"res://resources/symbols": 40,
		"res://resources/rewards": 1,
		"res://resources/synergies": 3,
	}
	for dir_path in minimums.keys():
		var n := _count_tres(dir_path)
		_check(n >= int(minimums[dir_path]), "%s ≥%d，实测 %d" % [dir_path, int(minimums[dir_path]), n])
	# 全量可加载 + 字段合法性
	var rooms := 0
	for fp in _all_tres("res://resources"):
		var res: Resource = load(fp)
		if res == null:
			_fail("加载失败 %s" % fp)
			continue
		if res is RoomData:
			rooms += 1
			var r: RoomData = res
			_check(r.kind in ["normal", "elite", "boss"], "kind 合法 %s" % fp)
			_check(r.act >= 1 and r.act <= 3, "act 合法 %s" % fp)
			_check(ElementCounter.is_valid_element(r.element), "element 合法 %s" % fp)
			_check(r.name != "", "name 非空 %s" % fp)
			for it in r.intents:
				_check(it != null and StatusSystem.INTENT_DEFS.has(it.id), "房间意图 id 已定义 %s (%s)" % [fp, it.id if it != null else "?"])
			if r.archetype != null:
				_check(r.archetype.id != "", "行为族引用有效 %s" % fp)
	_check(rooms >= 61, "RoomData 总数 ≥61，实测 %d" % rooms)


# 武器三层模型的内容约束（M6-01 B01 起逐批守护）：
# 火/冰/毒武器必须带本系状态；无元素武器零状态。
# 2026-11-20 更新：光/暗武器"零状态"旧断言已作废——commit 7d47177「光暗 DoT 补武器挂载」
# 是正式批准的设计变更（详见 docs/G0_3d_全量回归结果_2026-11-19.md:67），
# 光系 holy_burn / 暗系 shadow_blight 现为合法状态符号。光/暗武器改为"允许带本系 DoT"，
# 不再强制零状态；但仍不允许带火/冰/毒等非本系状态（避免属性语义串线）。
func _check_weapon_content() -> void:
	for fp in _all_tres("res://resources/weapon_templates"):
		var wd: WeaponData = load(fp)
		if wd == null:
			continue
		var statuses := {}
		var has_symbol := false
		for sw in wd.symbols:
			_check(sw != null and sw.symbol != null, "武器符号引用有效 %s" % fp)
			if sw == null or sw.symbol == null:
				continue
			has_symbol = true
			_check(sw.weight > 0.0, "符号权重 >0 %s" % fp)
			if sw.symbol.kind == "status":
				statuses[sw.symbol.status_type] = true
		_check(has_symbol, "武器至少 1 个符号 %s" % fp)
		# 火/冰/毒：必须带本系状态（既有约束）。
		# 光/暗：7d47177 补入本系 DoT（holy_burn / shadow_blight）后允许带状态，但非强制——
		#        若带状态则必须全是本系，禁止非本系状态串线；纯 damage 光暗武器同样合法。
		# 无元素：零状态。
		const STATUS_OF := {"fire": "burn", "ice": "frost", "poison": "poison",
			"light": "holy_burn", "dark": "shadow_blight"}
		if wd.element in ["fire", "ice", "poison"]:
			if wd.status_migrated:
				# T3-1：已迁移武器的状态符号离池，改由攻击后概率触发；
				# 数据里不再保留本系状态符号，这里反向断言它确实已离池。
				_check(not statuses.has(STATUS_OF[wd.element]), "已迁移武器本系状态符号已离池 %s (%s)" % [fp, wd.element])
			else:
				_check(statuses.has(STATUS_OF[wd.element]), "元素武器带本系状态 %s (%s)" % [fp, wd.element])
		elif wd.element in ["light", "dark"]:
			if not statuses.is_empty():
				var alien := false
				for st in statuses:
					if String(st) != String(STATUS_OF[wd.element]):
						alien = true
				_check(not alien, "光/暗武器状态均为本系 DoT %s (%s)" % [fp, wd.element])
		elif wd.element == "none":
			_check(statuses.is_empty(), "无元素武器零状态 %s" % fp)


# M6-C4：护符/消耗品内容约束（混合护符首次启用 downside_effect）。
func _check_items() -> void:
	const PASSIVE_EFFECTS := ["damage_bonus", "room_shield", "shield", "interference_resist", "damage_mult",
		"armor_pierce", "element_boost", "status_boost", "dot_reduce", "thorns", "dot_amp", "free_reroll",
		"first_hit", "heal", "charm_trigger"]
	# 2026-11-20 更新：trim_belt 由 commit 3998678「精简带子改为道具化」正式引入，
	# 旧枚举漏登记导致合法道具被误判；补入合法 effect 列表。
	const ACTIVE_EFFECTS := ["purify", "cleanse", "heal", "shield", "assault", "reroll", "element", "attack", "armor_shred", "trim_belt"]
	const DOWNSIDE_MULT_EFFECTS := ["damage_mult", "element_boost", "status_boost", "thorns", "first_hit"]
	var seen_ids := {}
	for fp in _all_tres("res://resources/charms") + _all_tres("res://resources/consumables"):
		var it: ItemData = load(fp)
		if it == null:
			_fail("装备加载失败 %s" % fp)
			continue
		_check(it.item_id != "" and it.item_name != "", "装备 id/名称非空 %s" % fp)
		_check(not seen_ids.has(it.item_id), "装备 item_id 唯一 %s (%s)" % [fp, it.item_id])
		seen_ids[it.item_id] = true
		if it.category == "passive":
			_check(PASSIVE_EFFECTS.has(it.effect), "护符 effect 合法 %s (%s)" % [fp, it.effect])
			if it.effect == "charm_trigger":
				_check(String(it.trigger_id) != "", "charm_trigger 必须配置非空 trigger_id %s" % fp)
			if it.downside_effect != "":
				_check(PASSIVE_EFFECTS.has(it.downside_effect), "护符负面 effect 合法 %s (%s)" % [fp, it.downside_effect])
				if it.downside_effect in DOWNSIDE_MULT_EFFECTS:
					_check(it.downside_mult > 0.0 and it.downside_mult < 1.0, "负面乘区 ∈(0,1) %s (=%s)" % [fp, it.downside_mult])
				else:
					_check(it.downside_value > 0, "负面数值 >0 %s (=%d)" % [fp, it.downside_value])
			else:
				_check(it.downside_value == 0 and it.downside_mult == 1.0, "无负面时不残留数值 %s" % fp)
		elif it.category == "active":
			_check(ACTIVE_EFFECTS.has(it.effect), "消耗品 effect 合法 %s (%s)" % [fp, it.effect])
			_check(it.charges >= 1, "消耗品 charges ≥1 %s" % fp)
			if it.effect in ["heal", "shield", "attack", "assault", "armor_shred", "reroll"]:
				_check(it.value > 0, "消耗品数值 >0 %s (%s=%d)" % [fp, it.effect, it.value])
			if it.effect == "attack":
				_check(ElementCounter.is_valid_element(it.element) and it.element != "none", "攻击消耗品元素合法 %s" % fp)
				if it.status_type != "":
					_check(it.status_value > 0, "攻击消耗品挂层 >0 %s" % fp)
			if it.effect == "element":
				_check(ElementCounter.is_valid_element(it.element) and it.element != "none", "精华元素合法 %s" % fp)
		else:
			_fail("装备 category 非法 %s (%s)" % [fp, it.category])


func _count_tres(dir_path: String) -> int:
	var n := 0
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return 0
	for f in dir.get_files():
		if f.ends_with(".tres"):
			n += 1
	return n


func _all_tres(root: String) -> Array[String]:
	var out: Array[String] = []
	var stack: Array[String] = [root]
	while not stack.is_empty():
		var dpath: String = stack.pop_back()
		var dir := DirAccess.open(dpath)
		if dir == null:
			continue
		for f in dir.get_files():
			if f.ends_with(".tres"):
				out.append(dpath + "/" + f)
		for dn in dir.get_directories():
			stack.append(dpath + "/" + dn)
	return out


func _check_elements() -> void:
	# 克制矩阵快照（互克对 + 毒链，v2 定稿）
	var expect := {
		["fire", "ice"]: 1.5, ["ice", "fire"]: 1.5,
		["light", "dark"]: 1.5, ["dark", "light"]: 1.5,
		["fire", "poison"]: 1.5, ["poison", "dark"]: 1.5,
		["ice", "poison"]: 1.0, ["poison", "fire"]: 0.85,
		["poison", "light"]: 0.85, ["dark", "poison"]: 0.85,
		["fire", "fire"]: 0.85, ["none", "fire"]: 1.0, ["fire", "none"]: 1.0,
	}
	for k in expect.keys():
		var m: float = ElementCounter.multiplier(k[0], k[1])
		_check(abs(m - float(expect[k])) < 0.001, "克制 %s→%s = %s" % [k[0], k[1], expect[k]])
	_check(ElementCounter.weakness("dark").size() == 2, "暗系弱点数（光+毒）")
	_check(ElementCounter.weakness("none").is_empty(), "无属性无弱点")


func _check_intents() -> void:
	var defs: Dictionary = StatusSystem.INTENT_DEFS
	# W3（2026-12-06）：新 id scramble/steal 必须与旧 id 一并定义（旧 id 保留一个版本，见 StatusSystem.INTERF_ALIAS）。
	# W4（2026-12-06）：重型干扰 attune/confuse 同步登记（不进权重表）。
	for id in ["attack", "heavy", "jam", "lock", "chaos", "auto_stop", "scramble", "steal", "attune", "confuse"]:
		_check(defs.has(id), "意图已定义 %s" % id)
	var purif: Dictionary = StatusSystem.INTENT_UNLOCK_ACT
	for k in purif.keys():
		_check(defs.has(k), "解锁表键均已定义 %s" % k)
	for act in StatusSystem.ACT_INTENT_WEIGHTS.keys():
		for kind in StatusSystem.ACT_INTENT_WEIGHTS[act].keys():
			var tbl: Dictionary = StatusSystem.ACT_INTENT_WEIGHTS[act][kind]
			var total := 0
			for k in tbl:
				total += int(tbl[k])
			_check(total > 0, "分档表正权重 act%d/%s" % [int(act), kind])
			for k in tbl.keys():
				_check(defs.has(k), "分档表意图已定义 act%d/%s/%s" % [int(act), kind, k])
	# Act1 分档不含任何需 Act2+ 解锁的意图
	for kind in StatusSystem.ACT_INTENT_WEIGHTS[1].keys():
		var tbl1: Dictionary = StatusSystem.ACT_INTENT_WEIGHTS[1][kind]
		for k in tbl1.keys():
			_check(int(purif.get(k, 1)) <= 1, "Act1 分档仅含解锁幕≤1 的意图（实测含 %s）" % k)
	# W6/R1（2026-12-06）：DIRECT_TYPES 单一真源——每个直接攻击意图都必须有定义 + 执行分支。
	var dir_script = load("res://scripts/battle/intent_director.gd")
	var exec_src: String = FileAccess.get_file_as_string("res://scripts/battle/enemy_system.gd")
	for id in dir_script.DIRECT_TYPES:
		_check(defs.has(id), "直接攻击意图已定义 %s" % id)
		_check(exec_src.contains('"%s"' % id), "直接攻击意图有执行分支 %s" % id)


# W2（2026-12-06）：固定短循环内容 lint——
#   1) 循环里的意图 id 必须已在 INTENT_DEFS 定义；
#   2) 循环自身不得出现 max+1 连续非攻击（含回绕），否则运行时会被强制改写、循环形同虚设；
#   3) ACT1/ACT2/ACT3 各 12 只普通怪必须全部配置非空循环（逐敌定稿草案 §2.1/§2.2/§2.3 的落地检查）。
func _check_intent_cycles() -> void:
	const DIRECT := ["attack", "heavy", "double"]
	var act1_normals := 0
	var act2_normals := 0
	var act3_normals := 0
	for fp in _all_tres("res://resources/rooms"):
		var r: RoomData = load(fp)
		if r == null:
			continue
		if String(r.kind) == "normal" and int(r.act) == 1:
			act1_normals += 1
			_check(r.intent_cycle.size() > 0, "ACT1 普通怪配置循环 %s" % fp)
		if String(r.kind) == "normal" and int(r.act) == 2:
			act2_normals += 1
			_check(r.intent_cycle.size() > 0, "ACT2 普通怪配置循环 %s" % fp)
		if String(r.kind) == "normal" and int(r.act) == 3:
			act3_normals += 1
			_check(r.intent_cycle.size() > 0, "ACT3 普通怪配置循环 %s" % fp)
		if r.intent_cycle.is_empty():
			continue
		# W11/R8：固定循环房不得再挂周期律法宣告（rule_every > 0），否则「循环 R 拍」与
		# 「每 rule_every 拍」双路径并发（W10 复核残留）。当前 scale_inquisitor 已是 0，此处防回归。
		if r.gimmick_params.has("rule_every"):
			_check(int(r.gimmick_params.get("rule_every", 0)) == 0,
				"循环房 rule_every 必须为 0 — %s (%s)" % [r.name, fp])
		var all_non := true
		for id in r.intent_cycle:
			_check(StatusSystem.INTENT_DEFS.has(String(id)), "循环意图 id 已定义 %s (%s)" % [fp, String(id)])
			if String(id) in DIRECT:
				all_non = false
		var maxs: int = int(r.max_non_attack_streak)
		_check(maxs >= 0, "连续非攻击上限 ≥0 %s" % fp)
		if maxs <= 0:
			continue
		if all_non:
			_fail("循环全为干扰但上限 >0（运行时会整段被改写）%s" % fp)
			continue
		# 展开两遍：第二遍跨越循环首尾，捕获回绕处的连续段。
		var best := 0
		var run := 0
		for rep in 2:
			for id in r.intent_cycle:
				if String(id) in DIRECT:
					run = 0
				else:
					run += 1
					best = maxi(best, run)
		_check(best <= maxs, "循环连续干扰 ≤%d %s（实测 %d）" % [maxs, fp, best])
	_check(act1_normals == 12, "ACT1 普通怪 12 只（实测 %d）" % act1_normals)
	_check(act2_normals == 12, "ACT2 普通怪 12 只（实测 %d）" % act2_normals)
	_check(act3_normals == 12, "ACT3 普通怪 12 只（实测 %d）" % act3_normals)


# ---------------------------------------------------------------------------
# 阶段 1（2026-12-14）· 全局怪物规则静态 lint
#   1) 复合干扰拍：compound_intents 必须在 cycle 内且不是直接攻击类型；
#   2) 每三拍直接攻击：普通 ≥2 直接/复合；精英 ≥1 完整直接；
#   3) 连续强控：循环（含回绕）不得出现两拍连续强控制；
#   4) 锁血：非最终 BOSS 的机制脚本不得覆写 hp_floor（最终 BOSS P3 钳制是唯一默认豁免）。
# ACT1（阶段 1）/ ACT2 普通（阶段 2）/ ACT3 普通（阶段 3）/ ACT2+ACT3 精英（阶段 4）/ ACT1+ACT2+ACT3 常规 BOSS（阶段 5）
# 必须全部通过；
# 不允许再靠放行清单永久豁免，阶段 5 清空；未被使用的放行条目视为过期并报错。
# ---------------------------------------------------------------------------
const RULE_DIRECT := ["attack", "heavy", "double"]
const RULE_STRONG := ["jam", "lock", "steal", "auto_stop", "confuse", "chaos", "scramble", "attune"]
const RULE_ALLOWLIST := "res://tests/data/monster_rule_allowlist.json"


func _check_monster_rules() -> void:
	var allow := {}
	if FileAccess.file_exists(RULE_ALLOWLIST):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(RULE_ALLOWLIST))
		if parsed is Dictionary:
			allow = parsed
	var entries: Array = allow.get("entries", [])
	_check(int(allow.get("until_stage", 0)) == 5,
		"放行清单 until_stage=5（阶段 5 必须清空）")
	for e in entries:
		_check(e is Dictionary and String(e.get("reason", "")).strip_edges() != "",
			"放行清单每条必须写 reason")
	var used := {}
	for fp in _all_tres("res://resources/rooms"):
		var r: RoomData = load(fp)
		if r == null:
			continue
		var act := int(r.act)
		var kind := String(r.kind)
		# 复合声明合法性（只约束固定循环房；回退房的干扰来自权重表）。
		if not r.intent_cycle.is_empty():
			for t in r.compound_intents:
				var tid := String(t)
				var legal: bool = r.intent_cycle.has(tid) and not (tid in RULE_DIRECT)
				_rule_check(legal, act, fp, "compound",
					"复合声明 %s 在循环内且非直接类型" % tid, used, entries)
		# 锁血结构检查：默认 hp_floor=-1，只有最终 BOSS 允许覆写。
		if not bool(r.final_boss):
			var gsrc := ""
			if r.gimmick_script != null and r.gimmick_script.resource_path != "":
				gsrc = FileAccess.get_file_as_string(r.gimmick_script.resource_path)
			_rule_check(not gsrc.contains("func hp_floor("), act, fp, "blood_lock",
				"非最终 BOSS 不覆写 hp_floor", used, entries)
		if r.intent_cycle.is_empty():
			continue
		var n := r.intent_cycle.size()
		var cyc: Array[String] = []
		for t in r.intent_cycle:
			cyc.append(String(t))
		if kind == "normal" or kind == "elite":
			var bad := ""
			for i in range(n):
				var hits := 0
				var full := 0
				for k in range(3):
					var t2 := cyc[(i + k) % n]
					if t2 in RULE_DIRECT:
						hits += 1
						full += 1
					elif r.compound_intents.has(t2):
						hits += 1
				if kind == "normal" and hits < 2:
					bad += " 起始%d:%d/3" % [i + 1, hits]
				if kind == "elite" and full < 1:
					bad += " 起始%d:0完整" % [i + 1]
			if bad == "":
				_rule_check(true, act, fp, "rhythm", "每三拍直接攻击规则", used, entries)
			else:
				_rule_check(false, act, fp, "rhythm",
					"每三拍直接攻击规则（%s）" % bad.strip_edges(), used, entries)
			var streak := false
			for i in range(n):
				if cyc[i] in RULE_STRONG and cyc[(i + 1) % n] in RULE_STRONG:
					streak = true
			_rule_check(not streak, act, fp, "strong_streak",
				"循环无连续强控", used, entries)
	# 过期放行条目：阶段 5 清空后这里应当为空。
	for e in entries:
		if not (e is Dictionary):
			_fail("放行清单条目必须为对象")
			continue
		var key := "%s|%s" % [String(e.get("path", "")), String(e.get("rule", ""))]
		if not used.has(key):
			_fail("放行清单条目已过期/未命中：%s（%s）" % [key, String(e.get("reason", ""))])


func _rule_check(ok: bool, act: int, fp: String, rule: String, label: String, used: Dictionary, entries: Array) -> void:
	if ok:
		_checks += 1
		return
	if act >= 1 and act <= 3:
		_fail("ACT%d 不允许放行：%s — %s (%s)" % [act, label, fp, rule])
		return
	var key := "%s|%s" % [fp, rule]
	for e in entries:
		if e is Dictionary and String(e.get("path", "")) == fp and String(e.get("rule", "")) == rule:
			used[key] = true
			print("LINT|ALLOW|%s|%s|%s" % [fp, rule, String(e.get("reason", ""))])
			_checks += 1
			return
	_fail("%s — %s (%s，ACT%d)" % [label, fp, rule, act])


func _check_balance() -> void:
	var b: Resource = load("res://resources/config/balance_config.tres")
	for field in ["player_hp_base", "crit_chance", "ante_act_step_hp", "ante_act_step_atk", "ante_room_step_hp", "ante_room_step_atk", "player_dmg_mult", "gold_per_coin"]:
		var v = b.get(field)
		_check(v != null and float(v) > 0.0, "BalanceConfig.%s > 0（=%s）" % [field, v])
	_check(float(b.crit_chance) < 1.0, "crit_chance < 1")
	_check(float(b.ante_act_step_hp) >= 1.0 and float(b.ante_act_step_atk) >= 1.0, "ante 幕间台阶 ≥1（递增曲线）")
	var hoc: float = float(b.heal_overflow_shield_cap_pct)
	_check(hoc > 0.0 and hoc <= 1.0, "heal_overflow_shield_cap_pct ∈ (0,1]（=%s）" % hoc)


func _check_battle_math() -> void:
	_check(abs(BattleMath.buff_damage_mult({}) - 1.0) < 0.001, "空增益乘区 = 1.0")
	_check(abs(BattleMath.agg_power_flat(2, 3, {}) - 5.0) < 0.001, "加法聚合 2+3=5")
	_check(abs(BattleMath.agg_damage_mult(1.5, {}) - 1.5) < 0.001, "乘法聚合空增益透传")


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("PASS  ", label)
	else:
		_fails += 1
		printerr("FAIL  ", label)


func _fail(label: String) -> void:
	_checks += 1
	_fails += 1
	printerr("FAIL  ", label)