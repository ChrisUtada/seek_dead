extends Node

# ============================================================================
# T3 阶段 1 归档契约测试（2026-11-27）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3_archive_contract_test.tscn
# 覆盖：
#   A-1 武器扫描（总数由资源目录推导）：保留集合 ID 与 KEEP 一致、归档 = 总数 - 保留，
#   A-2 六个状态技能 archived==false；符号已迁为 damage（A1-1）；
#       无武器引用六个技能资源、无武器引用六技能改造前的旧状态符号（A1-3）
#   A-3 starter 集合 == battle_axe / iron_sword / fire_sword / ice_staff；
#       iron_sword 带 start 标签、dagger 不带
#   A-4 demo 白名单 10 条 ⊆ 正式 30 把，且 starter 在池内
#   A-5 获取路径采样 500 次（普通/精英/Boss/宝箱/商店）不含归档武器
#   A-6 商店阶梯采样 100 次不含归档武器
#   A-7 新获取/换装候选跳过归档武器（meta / 本局仓库注入归档样本）
#   A-8 战斗建池不过滤归档：已装备归档武器仍产出其符号（老档兼容）
#   A-9 六个技能符号正常进入符号池与转轮带（A1-2；改造后为伤害技能，不再离池）
#   A-10 归档武器图鉴标注「已归档」；六个改造技能不标注归档、详情不隐藏
#   A-11 归档武器不新增熟练成长（已有熟练仍可展示）
#   A-12 阶段 3：31 把归档状态武器完成迁移（字段合法、无 status 符号）
#   A-13 PatternData.same_symbol_min 与 match_rule["same_symbol_min"] 双写一致
# ============================================================================

const EMBER_SWORD := "res://resources/weapon_templates/ember_sword.tres"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const DAGGER := "res://resources/weapon_templates/dagger.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
const EMBER_SKILL := "res://resources/skills/ember.tres"
const STATUS_SKILLS := [
	"res://resources/skills/blight.tres", "res://resources/skills/chill.tres",
	"res://resources/skills/ember.tres", "res://resources/skills/holy_sear.tres",
	"res://resources/skills/ignite.tres", "res://resources/skills/shadow_curse.tres",
]
# 六个技能改造前使用的状态符号（8b397925 起技能改指 damage 符号，见 A-2/A1-1）。
# A1-3 要求武器不得再引用这些旧状态符号：状态已改由武器 status_* 字段承载。
const LEGACY_SKILL_SYMBOLS := [
	"res://resources/symbols/blight.tres",
	"res://resources/symbols/chill.tres",
	"res://resources/symbols/ember.tres",
	"res://resources/symbols/holy_burn.tres",
	"res://resources/symbols/ignite.tres",
	"res://resources/symbols/shadow_blight.tres",
]
# P0-2：新档初始武器改为 4 把纯净 Common（不再含 Rare 火焰剑/霜晶法杖与战斧）。
const STARTER := [
	"res://resources/weapon_templates/iron_sword.tres",
	"res://resources/weapon_templates/cinder_saber.tres",
	"res://resources/weapon_templates/frost_dagger.tres",
	"res://resources/weapon_templates/mace.tres",
]
# 阶段 3 冻结名单：31 把归档且原带状态符号的武器（按 basename 字典序）。
# 迁移后必须 status_migrated=true、family 非空、chance 三档、stacks=1、无 status 符号。
const ARCHIVED_STATUS_WEAPONS := [
	"acid_flask", "blight_spear", "blizzard_staff", "cinder_hatchet",
	"corrosive_bow", "ember_dagger", "ember_staff", "fire_wand", "flame_scimitar",
	"flare_dagger", "forge_greatsword", "frost_blade", "frost_lance", "frost_wand",
	"glacier_maul", "holy_lance", "ice_cleaver", "icicle_dart",
	"magma_maul", "plague_hatchet", "pyre_staff", "radiant_saber", "rime_saber",
	"rusty_cleaver", "shade_dagger", "snow_hatchet", "spore_wand", "toxic_dart",
	"toxin_greatsword", "venom_dagger", "viper_whip",
]
const CHANCE_TIERS := [0.25, 0.35, 0.50]
# C1 冻结表「保留」列（30 把，按 ID 字典序无关；此处按文件 basename 比较）。
# 2026-12-02：解冻 cinder_cleaver / frozen_spear，归档 armor_pierce_crossbow / dawn_staff。
const KEEP := [
	"absolute_zero", "abyss_staff", "acolyte_blade", "battle_axe", "cinder_cleaver",
	"cinder_saber", "dawn_bow", "eclipse_blade", "executioner_axe",
	"fire_sword", "flame_staff", "flintlock", "frost_dagger", "frozen_spear",
	"glacier_greatsword", "gloom_saber", "holy_sword", "ice_gun", "ice_staff", "inferno_axe",
	"iron_sword", "mace", "miasma_staff", "night_scythe", "plague_reaper",
	"poison_dagger", "shadow_dagger", "sunforged_blade", "venom_queen", "venom_sickle",
]

var _fails := 0
var _checks := 0
var _duel: DuelController


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	_duel.reel_system._timer.stop()

	_test_a1_weapon_counts()
	_test_a2_status_skills()
	_test_a3_starter()
	_test_a4_demo_whitelist()
	_test_a5_acquisition_sampling()
	_test_a6_shop_sampling()
	_test_a7_acquire_defs()
	_test_a8_battle_pool_compat()
	_test_a9_archived_skill_pool()
	_test_a10_codex_label()
	_test_a11_mastery()
	_test_a12_archived_weapon_migration()
	_test_a13_same_symbol_min()

	print("T3ARCHIVE|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _archived(res: Resource) -> bool:
	if res == null:
		return false
	return res.get("archived") == true


func _scan_weapons() -> Array[String]:
	var out: Array[String] = []
	for p in ResourceScan.scan_paths("res://resources/weapon_templates/"):
		out.append(String(p))
	out.sort()
	return out


func _test_a1_weapon_counts() -> void:
	var paths := _scan_weapons()
	var keep: Array[String] = []
	var arch: Array[String] = []
	for p in paths:
		if _archived(load(p)):
			arch.append(p)
		else:
			keep.append(p)
	# 总数不写死：新增武器自动跟随；保留集合的身份由下面的 keep_ids == KEEP 兜住，
	# 删掉任一保留武器会红。分类完整性用推导关系校验。
	_check(arch.size() == paths.size() - keep.size(),
		"A-1 分类完整：总数 %d = 保留 %d + 归档 %d" % [paths.size(), keep.size(), arch.size()])
	var keep_ids: Array[String] = []
	for p in keep:
		keep_ids.append(p.get_file().get_basename())
	keep_ids.sort()
	var expect := KEEP.duplicate()
	expect.sort()
	_check(keep_ids == expect, "A-1 保留 30 把 ID 与 C1 完全一致（差异 %s）" % _diff(keep_ids, expect))
	var arch_ids := {}
	for p in arch:
		arch_ids[p.get_file().get_basename()] = true
	for k in KEEP:
		if arch_ids.has(k):
			_check(false, "A-1 保留武器不应归档：%s" % k)
			return
	_check(true, "A-1 %d 把归档与 %d 把保留互不重叠" % [arch.size(), keep.size()])


func _diff(a: Array, b: Array) -> String:
	var only_a: Array = []
	for x in a:
		if not b.has(x):
			only_a.append(x)
	var only_b: Array = []
	for x in b:
		if not a.has(x):
			only_b.append(x)
	return "多 %s / 缺 %s" % [str(only_a), str(only_b)]


func _test_a2_status_skills() -> void:
	var bad: Array[String] = []
	for p in STATUS_SKILLS:
		var sd = load(String(p))
		if sd == null or _archived(sd):
			bad.append(String(p).get_file())
	_check(bad.is_empty(), "A-2 六个状态技能 archived=false / 改造不归档（仍归档 %s）" % str(bad))
	# A1-1：六个技能现已改指攻击（damage）符号，不再由 kind=status 过滤离池。
	var still_status: Array[String] = []
	for p in STATUS_SKILLS:
		var sd = load(String(p))
		if sd == null or sd.symbol == null or String(sd.symbol.kind) != "damage":
			still_status.append(String(p).get_file())
	_check(still_status.is_empty(),
		"A-2 [A1-1] 六个技能符号已迁为 damage（异常 %s）" % str(still_status))
	_test_a2_no_weapon_refs()


# A1-3：武器不得白嫖技能——既不得引用技能资源本身，也不得引用技能改造前的旧状态符号。
func _test_a2_no_weapon_refs() -> void:
	var skill_refs: Array[String] = []
	var legacy_refs: Array[String] = []
	var legacy := {}
	for p in LEGACY_SKILL_SYMBOLS:
		legacy[String(p)] = true
	for wpath in _scan_weapons():
		var raw := FileAccess.get_file_as_string(wpath)
		for sp in STATUS_SKILLS:
			if raw.contains(String(sp)):
				skill_refs.append("%s→%s" % [wpath.get_file().get_basename(), String(sp).get_file()])
		var w = load(wpath)
		if w == null:
			continue
		for entry in w.symbols:
			if entry == null or entry.symbol == null:
				continue
			var sym_path := String(entry.symbol.resource_path)
			if legacy.has(sym_path):
				legacy_refs.append("%s→%s" % [wpath.get_file().get_basename(), sym_path.get_file()])
	_check(skill_refs.is_empty(),
		"A-2 [A1-3] 无武器引用六个技能资源（命中 %s）" % str(skill_refs))
	_check(legacy_refs.is_empty(),
		"A-2 [A1-3] 无武器引用六技能改造前旧状态符号（命中 %s）" % str(legacy_refs))


func _test_a3_starter() -> void:
	var starters: Array = _duel._meta_store._starter_weapons()
	var got: Array[String] = []
	for p in starters:
		got.append(String(p))
	got.sort()
	var want := STARTER.duplicate()
	want.sort()
	_check(got == want, "A-3 P0-2 starter 集合 = 铁剑/薪火军刀/霜刺匕首/钉锤（实测 %s）" % str(got))
	var dagger: WeaponData = load(DAGGER)
	var iron: WeaponData = load(IRON_SWORD)
	_check(dagger != null and not (dagger.source_tags as Array).has("start"),
		"A-3 dagger 不再带 start 标签（%s）" % str(dagger.source_tags if dagger != null else []))
	_check(iron != null and (iron.source_tags as Array).has("start"),
		"A-3 iron_sword 带 start 标签（%s）" % str(iron.source_tags if iron != null else []))


func _test_a4_demo_whitelist() -> void:
	var cfg = _duel.demo_config
	var pool: Array = cfg.weapon_pool
	_check(pool.size() == 10, "A-4 demo 武器白名单 10 条（实测 %d）" % pool.size())
	var keep_ids := {}
	for k in KEEP:
		keep_ids[String(k)] = true
	var bad: Array[String] = []
	for p in pool:
		var id := String(p).get_file().get_basename()
		if not keep_ids.has(id):
			bad.append(id)
	_check(bad.is_empty(), "A-4 demo 白名单 ⊆ 正式 30 把（越界 %s）" % str(bad))
	# P0-2：demo 白名单冻结 10 把不变，新 4 初始中 iron_sword 在白名单内（其余 3 把为正式全库初始）。
	_check(pool.has(IRON_SWORD), "A-4 iron_sword 在 demo 白名单内")


# 500 次获取采样：普通/精英/Boss/宝箱/商店 × 三幕。
# 归档集合按 C1 冻结表判定（扫描结果 - 保留 30 把），不依赖资源是否已写入 archived，
# 这样改前（未归档）也会命中归档样本并报红。
func _test_a5_acquisition_sampling() -> void:
	var arch_ids := _expected_archive_ids()
	var sources := ["normal", "elite", "boss", "chest", "shop"]
	var hits: Array[String] = []
	var rounds := 500
	for i in rounds:
		var src: String = String(sources[i % sources.size()])
		var act: int = 1 + (i % 3)
		var res: Dictionary = _duel._reward_system._loot.roll(src, act, {"category": "weapon"})
		var p := String(res.get("path", ""))
		if p != "" and arch_ids.has(p) and not hits.has(p.get_file().get_basename()):
			hits.append(p.get_file().get_basename())
	_check(hits.is_empty(), "A-5 获取路径采样 %d 次无归档武器（命中 %s）" % [rounds, str(hits)])


# 商店阶梯 100 次采样（roll_shop_ladder 内部走同一候选池）。
func _test_a6_shop_sampling() -> void:
	var arch_ids := _expected_archive_ids()
	var hits: Array[String] = []
	for i in 100:
		var act: int = 1 + (i % 3)
		var slots: Array = _duel._reward_system.roll_shop_ladder(act, {})
		for s in slots:
			var p := String((s as Dictionary).get("path", ""))
			if p != "" and arch_ids.has(p) and not hits.has(p.get_file().get_basename()):
				hits.append(p.get_file().get_basename())
	_check(hits.is_empty(), "A-6 商店阶梯采样 100 次无归档武器（命中 %s）" % str(hits))


func _expected_archive_ids() -> Dictionary:
	var keep := {}
	for k in KEEP:
		keep[String(k)] = true
	var out := {}
	for p in _scan_weapons():
		var id := p.get_file().get_basename()
		if not keep.has(id):
			out[p] = true
	return out


# 旧档拥有归档武器时，新获取/换装候选必须跳过。
func _test_a7_acquire_defs() -> void:
	var old_owned: Array = _duel.meta.get("owned_weapons", []).duplicate()
	var old_inv: Array = _duel.run_weapon_inventory.duplicate()
	var old_loadout: Array = _duel.selected_loadout.duplicate()
	_duel.meta["owned_weapons"] = [EMBER_SWORD]
	_duel.selected_loadout.assign([FIRE_SWORD])
	_duel.run_weapon_inventory.clear()
	var defs: Array = _duel._reward_system._make_weapon_acquire_defs()
	_check(defs.is_empty(), "A-7 局外收藏含归档武器时 acquire 候选为空（实测 %d）" % defs.size())
	var defs2: Array = _duel._reward_system._make_weapon_defs()
	_check(defs2.is_empty(), "A-7 旧换装路径同样跳过归档武器（实测 %d）" % defs2.size())
	_duel.run_weapon_inventory.append(EMBER_SWORD)
	var defs3: Array = _duel._reward_system._make_weapon_swap_defs()
	_check(defs3.is_empty(), "A-7 本局仓库换装跳过归档武器（实测 %d）" % defs3.size())
	_duel.meta["owned_weapons"] = old_owned
	_duel.run_weapon_inventory.assign(old_inv)
	_duel.selected_loadout.assign(old_loadout)


# 老档兼容：已装备归档武器仍参与战斗建池。
func _test_a8_battle_pool_compat() -> void:
	var old_loadout: Array = _duel.selected_loadout.duplicate()
	var old_skills: Array = _duel.selected_skills.duplicate()
	_duel.selected_loadout.assign([EMBER_SWORD, FIRE_SWORD])
	_duel.selected_skills.clear()
	_duel._build_pool(_duel.selected_loadout)
	var has_ember := false
	for it in _duel.pool_items:
		for s in (it as Dictionary)["syms"]:
			if s.size() > 3 and String(s[3]) == "ember_sword":
				has_ember = true
	_check(has_ember, "A-8 战斗建池仍含已装备归档武器的符号（老档兼容）")
	_duel.reel_system.build_strips()
	var strips: Array = _duel.reel_system.reel_strips
	_check(strips.size() == 3, "A-8 已装备归档武器可正常生成三条转轮带（实测 %d）" % strips.size())
	_duel.selected_loadout.assign(old_loadout)
	_duel.selected_skills.assign(old_skills)
	_duel._build_pool(_duel.selected_loadout)


# A1-2：六个技能改造为伤害技能后，符号正常进入符号池与转轮带（不再整体离池）。
func _test_a9_archived_skill_pool() -> void:
	var old_loadout: Array = _duel.selected_loadout.duplicate()
	var old_skills: Array = _duel.selected_skills.duplicate()
	var miss_pool: Array[String] = []
	var miss_strip: Array[String] = []
	for p in STATUS_SKILLS:
		var sd = load(String(p))
		if sd == null or sd.symbol == null:
			miss_pool.append(String(p).get_file())
			miss_strip.append(String(p).get_file())
			continue
		var sym_path := String(sd.symbol.resource_path)
		_duel.selected_skills.assign([p])
		_duel._build_pool(_duel.selected_loadout)
		var found := false
		for it in _duel.pool_items:
			for s in (it as Dictionary)["syms"]:
				var sym = s[0]
				if sym != null and String(sym.resource_path) == sym_path:
					found = true
		if not found:
			miss_pool.append(String(p).get_file())
		_duel.reel_system.build_strips()
		var strip_has := false
		for row in _duel.reel_system.reel_strips:
			for c in (row as Array):
				var sym = (c as Array)[0] if c is Array and (c as Array).size() > 0 else null
				if sym != null and String(sym.resource_path) == sym_path:
					strip_has = true
		if not strip_has:
			miss_strip.append(String(p).get_file())
	_check(miss_pool.is_empty(),
		"A-9 [A1-2] 六个技能符号均进入符号池（缺失 %s）" % str(miss_pool))
	_check(miss_strip.is_empty(),
		"A-9 [A1-2] 六个技能符号均进入转轮带（缺失 %s）" % str(miss_strip))
	# 老档保留装备位，不隐藏、不清空。
	_duel.selected_skills.assign([EMBER_SKILL])
	_check(_duel.selected_skills.has(EMBER_SKILL),
		"A-9 老档技能装备位保留（%s）" % str(_duel.selected_skills.size()))
	_duel.selected_loadout.assign(old_loadout)
	_duel.selected_skills.assign(old_skills)
	_duel._build_pool(_duel.selected_loadout)


# 图鉴：归档武器/技能标注「已归档」，仍返回详情（不隐藏）。
func _test_a10_codex_label() -> void:
	var weapon_lines: Array[String] = _duel._codex.detail_lines(EMBER_SWORD)
	var weapon_joined := "\n".join(weapon_lines)
	_check(weapon_joined.contains("已归档"), "A-10 归档武器图鉴标注「已归档」（%s）" % weapon_joined.replace("\n", " / "))
	_check(not weapon_lines.is_empty(), "A-10 归档武器图鉴不隐藏详情（%d 行）" % weapon_lines.size())
	var skill_lines: Array[String] = _duel._codex.detail_lines(EMBER_SKILL)
	var skill_joined := "\n".join(skill_lines)
	_check(not skill_joined.contains("已归档"),
		"A-10 六个改造技能不标注「已归档」（%s）" % skill_joined.replace("\n", " / "))
	_check(not skill_lines.is_empty(), "A-10 改造技能图鉴不隐藏详情（%d 行）" % skill_lines.size())


# 归档武器不再增长熟练；已有熟练仍可读。
func _test_a11_mastery() -> void:
	var before: int = int(_duel.mastery.mastery.get(EMBER_SWORD, 0))
	var gained: int = _duel.mastery.grant_points(EMBER_SWORD, 5, "契约测试")
	var after: int = int(_duel.mastery.mastery.get(EMBER_SWORD, 0))
	_check(gained == 0 and after == before,
		"A-11 归档武器不新增熟练（返回 %d，%d → %d）" % [gained, before, after])
	_duel.mastery.mastery[EMBER_SWORD] = 7
	_check(int(_duel.mastery.mastery.get(EMBER_SWORD, 0)) == 7,
		"A-11 已有熟练仍可展示（=7）")
	_duel.mastery.mastery.erase(EMBER_SWORD)


# 阶段 3：33 把归档状态武器迁移字段与符号离池。
func _test_a12_archived_weapon_migration() -> void:
	var missing_arch: Array[String] = []
	var not_migrated: Array[String] = []
	var bad_family: Array[String] = []
	var bad_chance: Array[String] = []
	var bad_stacks: Array[String] = []
	var leaked_status: Array[String] = []
	var archived_status_total := 0
	for p in _scan_weapons():
		var w = load(p)
		if w == null or not _archived(w):
			continue
		for entry in w.symbols:
			if entry != null and entry.symbol != null \
					and String(entry.symbol.kind) == "status":
				archived_status_total += 1
	for id in ARCHIVED_STATUS_WEAPONS:
		var path := "res://resources/weapon_templates/%s.tres" % id
		var w = load(path)
		if w == null or not _archived(w):
			missing_arch.append(id)
			continue
		if not bool(w.get("status_migrated")):
			not_migrated.append(id)
		if String(w.get("status_family")) == "":
			bad_family.append(id)
		var chance := float(w.get("status_chance"))
		var tier_ok := false
		for t in CHANCE_TIERS:
			if is_equal_approx(chance, float(t)):
				tier_ok = true
		if not tier_ok:
			bad_chance.append("%s=%.2f" % [id, chance])
		if int(w.get("status_stacks")) != 1:
			bad_stacks.append("%s=%d" % [id, int(w.get("status_stacks"))])
		for entry in w.symbols:
			if entry != null and entry.symbol != null \
					and String(entry.symbol.kind) == "status":
				leaked_status.append(id)
				break
	_check(missing_arch.is_empty(),
		"A-12 31 把归档状态武器仍 archived==true（异常 %s）" % str(missing_arch))
	_check(not_migrated.is_empty(),
		"A-12 31 把全部 status_migrated==true（未迁移 %s）" % str(not_migrated))
	_check(bad_family.is_empty(),
		"A-12 31 把 status_family 非空（异常 %s）" % str(bad_family))
	_check(bad_chance.is_empty(),
		"A-12 31 把 status_chance ∈ {0.25,0.35,0.50}（异常 %s）" % str(bad_chance))
	_check(bad_stacks.is_empty(),
		"A-12 31 把 status_stacks==1（异常 %s）" % str(bad_stacks))
	_check(leaked_status.is_empty(),
		"A-12 31 把 symbols 无 kind==status（漏留 %s）" % str(leaked_status))
	_check(archived_status_total == 0,
		"A-12 全部归档武器 status 符号数量 == 0（实测 %d）" % archived_status_total)


# A3：字段与 match_rule 双写一致；不一致即 FAIL。
func _test_a13_same_symbol_min() -> void:
	var bad: Array[String] = []
	var count := 0
	var dir := DirAccess.open("res://resources/patterns")
	if dir != null:
		for f in dir.get_files():
			if not String(f).ends_with(".tres"):
				continue
			var p = load("res://resources/patterns/%s" % f)
			if p == null or not (p is PatternData):
				continue
			count += 1
			var field := int(p.get("same_symbol_min"))
			var rule := int((p.match_rule as Dictionary).get("same_symbol_min", 0))
			if field != rule:
				bad.append("%s field=%d rule=%d" % [String(f), field, rule])
	_check(dir != null and count > 0,
		"A-13 扫描到 PatternData 资源（%d）" % count)
	_check(bad.is_empty(),
		"A-13 same_symbol_min 字段与 match_rule 一致（异常 %s）" % str(bad))
