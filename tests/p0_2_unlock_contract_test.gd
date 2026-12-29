extends Node

# P0-2 初始装备收敛 + 62 项渐进解锁契约测试。
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/p0_2_unlock_contract_test.tscn
# 注意：必须在隔离 APPDATA 下运行（会写入并落盘 user://lobby_data.json 做持久化验证）。

const U = preload("res://scripts/systems/unlock_system.gd")
const LoadoutCatalogScript = preload("res://scripts/loadout/loadout_catalog.gd")
const LootPoolScript = preload("res://scripts/systems/loot_pool.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")

const IRON := "res://resources/weapon_templates/iron_sword.tres"
const CINDER := "res://resources/weapon_templates/cinder_saber.tres"
const FROST_D := "res://resources/weapon_templates/frost_dagger.tres"
const MACE := "res://resources/weapon_templates/mace.tres"
const FIRE := "res://resources/weapon_templates/fire_sword.tres"
const ICE_ST := "res://resources/weapon_templates/ice_staff.tres"
const AXE_EX := "res://resources/weapon_templates/executioner_axe.tres"
const GUARD := "res://resources/charms/guard_charm.tres"
const PILGRIM := "res://resources/charms/pilgrim_ward.tres"

var _fails := 0
var _checks := 0
var _duel = null


func _ready() -> void:
	_run()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await get_tree().process_frame
	var lobby_backup: Dictionary = SaveSystem.load_lobby_data().duplicate(true)
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	var meta_backup: Dictionary = _duel.meta.duplicate(true)

	_reset_real_to_fresh()
	_test_first_frame_lock_provider()
	_test_inventory_closure()
	_test_fresh_starter_and_soft_default()
	_test_progressive_rules_and_persistence()
	_test_legacy_migration_and_fallback()
	_test_loadout_lock_contract()
	_test_loot_filter_and_no_empty_slots()
	_test_zero_global_rng()

	_duel.meta.clear()
	for k in meta_backup.keys():
		_duel.meta[k] = meta_backup[k]
	if _duel.get("_unlock_system") != null:
		_duel._unlock_system.initialize(false)
	SaveSystem.save_lobby_data(lobby_backup)
	SaveSystem.flush_lobby_data()

	print("---")
	print("P02U|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _reset_real_to_fresh() -> void:
	var m := {"owned_weapons": U.starter_weapon_paths(), "owned_charms": U.starter_charm_paths(),
		"career": {"bosses": []}}
	var fresh = U.new(null, m)
	fresh.initialize(false)
	_duel.meta["unlocks"] = m["unlocks"].duplicate(true)
	_duel.meta["owned_weapons"] = m["owned_weapons"].duplicate()
	_duel.meta["owned_charms"] = m["owned_charms"].duplicate()
	_duel._unlock_system.initialize(false)
	_duel._unlock_system.reset_run_state()
	_duel._meta_store.save_meta()


func _test_inventory_closure() -> void:
	var wpaths: Array = U.catalog_paths("weapon")
	var cpaths: Array = U.catalog_paths("passive")
	_check(wpaths.size() == 30 and U.WEAPON_RULES.size() == 30, "30 把正式武器规则表规模 30")
	_check(cpaths.size() == 32 and U.CHARM_RULES.size() == 32, "32 个常规护符规则表规模 32")
	var wset := {}
	var wbad: Array = []
	for p in wpaths:
		if wset.has(p):
			wbad.append(p)
		wset[p] = true
		var r = load(p)
		if r == null or r.get("archived") == true:
			wbad.append(p)
	_check(wbad.is_empty(), "武器规则表无重复、无归档、资源全部有效")
	var cset := {}
	var cbad: Array = []
	for p in cpaths:
		if cset.has(p):
			cbad.append(p)
		cset[p] = true
		var r = load(p)
		if r == null or r.get("archived") == true or String(r.get("rarity")) == "relic":
			cbad.append(p)
	_check(cbad.is_empty(), "护符规则表无重复、无归档、不含信物、资源全部有效")

	# 与资源目录非归档武器 / 非信物非归档护符全集做集合对账（防遗漏）。
	var dir_w := {}
	for p in ResourceScan.scan_paths("res://resources/weapon_templates/"):
		var r = load(p)
		if r != null and r.get("archived") != true:
			dir_w[String(p)] = true
	var diff_w: Array = []
	for p in dir_w.keys():
		if not wset.has(p):
			diff_w.append(p)
	for p in wset.keys():
		if not dir_w.has(p):
			diff_w.append(p)
	_check(diff_w.is_empty(), "30 把正式武器与目录非归档全集 100%% 对齐（差异 %d）" % diff_w.size())

	var relic_count := 0
	var dir_c := {}
	for p in ResourceScan.scan_paths("res://resources/charms/"):
		var r = load(p)
		if r == null or r.get("archived") == true:
			continue
		if String(r.get("rarity")) == "relic":
			relic_count += 1
			if cset.has(String(p)):
				cbad.append(p)
		else:
			dir_c[String(p)] = true
	_check(relic_count == 13, "Boss 信物 13/13 识别且全部豁免规则表（实测 %d）" % relic_count)
	var diff_c: Array = []
	for p in dir_c.keys():
		if not cset.has(p):
			diff_c.append(p)
	for p in cset.keys():
		if not dir_c.has(p):
			diff_c.append(p)
	_check(diff_c.is_empty() and cbad.is_empty(), "32 个常规护符与目录非信物全集 100%% 对齐且信物零混入（差异 %d）" % diff_c.size())


func _test_first_frame_lock_provider() -> void:
	_reset_real_to_fresh()
	var lo = _duel.hud.loadout_screen
	# duel.tscn 实例化后测试侧不手动赋值：provider 必须指向本局 _unlock_system，未解锁卡首帧即返回锁态
	_check(lo.lock_info_provider.is_valid() and lo.lock_info_provider.get_object() == _duel._unlock_system
		and bool(lo._lock_info("weapon", AXE_EX).get("unlocked", true)) == false
		and bool(lo._lock_info("weapon", IRON).get("unlocked", false)) == true,
		"首帧未手动赋值时 lock_info_provider 已有效且未解锁项 _lock_info 返回 unlocked=false")

	# 独立新实例验证 configure 当场绑定（排除 duel_controller.gd:580 事后补设干扰）+ 老档 Rare 在 show_screen 前剔除
	var saved_sel: Array = _duel.selected_loadout.duplicate()
	var fresh_lo = (load("res://scenes/ui/loadout_scene.tscn") as PackedScene).instantiate()
	_duel.add_child(fresh_lo)
	fresh_lo.configure(_duel, _duel.hud)
	var bound_at_configure: bool = fresh_lo.lock_info_provider.is_valid()
	_duel.selected_loadout.assign([FIRE, AXE_EX])
	fresh_lo.apply_soft_default()
	fresh_lo._ensure_legal_selection()
	_check(bound_at_configure and not _duel.selected_loadout.has(FIRE) and not _duel.selected_loadout.has(AXE_EX)
		and _duel.selected_loadout.size() == _duel.LOADOUT_MIN,
		"configure 当场（show_screen 前）绑定 lock_info_provider，老档带入未解锁/Rare 武器首屏即被剔除并补足合法 Common")
	_duel.remove_child(fresh_lo)
	fresh_lo.queue_free()
	_duel.selected_loadout.assign(saved_sel)


func _test_fresh_starter_and_soft_default() -> void:
	var us = _duel._unlock_system
	var wok := 0
	for p in U.catalog_paths("weapon"):
		if us.is_unlocked("weapon", p):
			wok += 1
	_check(wok == 4 and us.is_unlocked("weapon", IRON) and us.is_unlocked("weapon", CINDER)
		and us.is_unlocked("weapon", FROST_D) and us.is_unlocked("weapon", MACE)
		and not us.is_unlocked("weapon", FIRE), "新档仅解锁指定 4 把 Common 武器")
	var cok := 0
	for p in U.catalog_paths("passive"):
		if us.is_unlocked("passive", p):
			cok += 1
	_check(cok == 2 and us.is_unlocked("passive", GUARD) and us.is_unlocked("passive", PILGRIM),
		"新档仅解锁指定 2 个 Common 护符")

	var lo = _duel.hud.loadout_screen
	lo.lock_info_provider = Callable(us, "lock_info")
	_duel.selected_loadout.clear()
	_duel.selected_skills.clear()
	_duel.selected_charms.clear()
	_duel.selected_consumables.clear()
	lo.apply_soft_default()
	_check(_duel.selected_loadout == [IRON, CINDER] or (
		_duel.selected_loadout.size() == 2 and _duel.selected_loadout[0] == IRON and _duel.selected_loadout[1] == CINDER),
		"apply_soft_default 精确预选 iron_sword + cinder_saber（实测 %s）" % str(_duel.selected_loadout))
	_check(_duel.selected_charms.size() == 1 and _duel.selected_charms[0] == GUARD,
		"apply_soft_default 精确预选 guard_charm（实测 %s）" % str(_duel.selected_charms))


func _sample_room(kind: String, act: int, final_b: bool = false, poison_elem: bool = false):
	for r in _duel.ALL_ROOMS:
		if String(r.kind) != kind or int(r.act) != int(act):
			continue
		if bool(r.final_boss) != final_b:
			continue
		if poison_elem and String(r.get("element")) != "poison":
			continue
		return r
	return null


func _test_progressive_rules_and_persistence() -> void:
	var m := {"owned_weapons": [], "owned_charms": [], "career": {"bosses": []}}
	var us = U.new(null, m)
	us.initialize(false)
	var normal_r = _sample_room("normal", 1)
	var elite_r = _sample_room("elite", 1)
	var boss1_r = _sample_room("boss", 1)
	var boss3_r = _sample_room("boss", 3)
	if boss3_r == null:
		for r in _duel.ALL_ROOMS:
			if String(r.kind) == "boss" and int(r.act) == 3 and not bool(r.final_boss):
				boss3_r = r
				break

	us.on_battle_won(normal_r)
	us.on_battle_won(normal_r)
	_check(not us.is_unlocked("weapon", AXE_EX) and us.is_unlocked("passive", "res://resources/charms/regen_charm.tres"),
		"T1 节奏：2 胜解锁护符 regen_charm，3 武器尚未解锁")
	us.on_battle_won(normal_r)
	_check(us.is_unlocked("weapon", AXE_EX) and us.is_unlocked("weapon", "res://resources/weapon_templates/flintlock.tres")
		and us.is_unlocked("weapon", "res://resources/weapon_templates/glacier_greatsword.tres"),
		"T1-A：累计 3 胜解锁 executioner_axe / flintlock / glacier_greatsword")

	us.record_status_applied("poison", 10)
	_check(us.is_unlocked("weapon", "res://resources/weapon_templates/venom_sickle.tres"), "T1-B：施加 10 层中毒解锁 venom_sickle")
	us.on_turn_settled({"triple": true})
	_check(us.is_unlocked("weapon", "res://resources/weapon_templates/acolyte_blade.tres"), "T1-C：有效三连解锁 acolyte_blade")
	if elite_r != null:
		us.on_battle_won(elite_r)
	else:
		us.meta["unlocks"]["stats"]["elites_defeated"] = 1
		us.evaluate_now()
	_check(us.is_unlocked("weapon", "res://resources/weapon_templates/gloom_saber.tres"), "T1-D：击败 1 精英解锁 gloom_saber")
	us.record_armor_break()
	_check(us.is_unlocked("weapon", "res://resources/weapon_templates/battle_axe.tres"), "T1-E：破甲解锁 battle_axe（Common）")

	# T2-D：灼烧 10 层 + 1 Boss → fire_sword 解锁但 loadout_allowed=false（仅局内）
	us.record_status_applied("burn", 10)
	if boss1_r != null:
		us.on_battle_won(boss1_r)
	else:
		m["unlocks"]["stats"]["boss_kills"] = 1
		m["unlocks"]["stats"]["act1_clears"] = 1
		us.evaluate_now()
	var fire_li: Dictionary = us.lock_info("weapon", FIRE)
	_check(us.is_unlocked("weapon", FIRE) and fire_li.get("unlocked") == true and fire_li.get("loadout_allowed") == false,
		"T2-D：灼烧+Boss 解锁 fire_sword 且 loadout_allowed=false（Rare 仅局内）")
	_check(m["owned_weapons"].has(FIRE), "新解锁武器同步补入 owned_weapons 兼容旧图鉴")

	# T2/T3 高层规则：状态伤害、不同 Boss、ACT3 Boss、终局
	us.record_status_damage(45)
	_check(us.is_unlocked("weapon", "res://resources/weapon_templates/poison_dagger.tres"), "T2-A：单局状态伤害≥40 解锁 poison_dagger")
	if boss3_r != null:
		us.meta["unlocks"]["stats"]["boss_ids"] = ["a", "b", "c"]
		us.meta["unlocks"]["stats"]["unique_bosses"] = 3
		us.meta["unlocks"]["stats"]["boss_kills"] = 4
		us.on_battle_won(boss3_r)
		_check(us.is_unlocked("weapon", "res://resources/weapon_templates/flame_staff.tres")
			and us.is_unlocked("passive", "res://resources/charms/pyre_sigil.tres"),
			"T3-E / T3-2：击败 ACT3 常规 Boss 解锁 Epic 武器组与 T3-2 护符组")
	_check(us.lock_info("weapon", "res://resources/weapon_templates/flame_staff.tres").get("loadout_allowed") == false,
		"Epic 武器 flame_staff 同样 loadout_allowed=false")
	us.on_final_cleared()
	us.on_final_cleared()
	_check(int(m["unlocks"]["stats"]["final_clears"]) == 1
		and us.is_unlocked("weapon", "res://resources/weapon_templates/sunforged_blade.tres")
		and us.is_unlocked("weapon", "res://resources/weapon_templates/eclipse_blade.tres")
		and us.is_unlocked("passive", "res://resources/charms/crush_seal.tres"),
		"T3-F / T3-3：终局解锁太阳锻刃/蚀刃/crush_seal 且重复和解不重复计数")

	# 持久化：真实 controller 上达成中毒 10 层触发落盘，随后清内存缓存从 lobby_data.json 重读。
	_duel._unlock_system.record_status_applied("poison", 10)
	_check(_duel._unlock_system.is_unlocked("weapon", "res://resources/weapon_templates/venom_sickle.tres"),
		"真实链路 record_status_applied 立即解锁 venom_sickle")
	SaveSystem.set("_lobby_loaded", false)
	var disk_lobby: Dictionary = SaveSystem.load_lobby_data()
	var saved_anvil = disk_lobby.get(_duel.ANVIL_SAVE_KEY, {})
	var saved_uw: Array = saved_anvil.get("unlocks", {}).get("unlocked_weapons", []) if saved_anvil is Dictionary else []
	_check(saved_uw.has("res://resources/weapon_templates/venom_sickle.tres"),
		"lobby_data.json 落盘含 meta.unlocks.unlocked_weapons 新解锁项")
	var reload_meta: Dictionary = saved_anvil.duplicate(true)
	var us_reload = U.new(null, reload_meta)
	us_reload.initialize(true)
	_check(us_reload.is_unlocked("weapon", "res://resources/weapon_templates/venom_sickle.tres"),
		"模拟重启重载后解锁状态保留")


func _test_legacy_migration_and_fallback() -> void:
	var mirror := "res://resources/charms/mirror_charm.tres"
	var old_m := {
		"owned_weapons": [FIRE, ICE_ST, AXE_EX],
		"owned_charms": [mirror, GUARD],
		"career": {"bosses": ["boss_a", "boss_b", "boss_c"]},
	}
	var old_us = U.new(null, old_m)
	old_us.initialize(true)
	_check(old_us.is_unlocked("weapon", FIRE) and old_us.is_unlocked("weapon", ICE_ST)
		and old_us.is_unlocked("weapon", AXE_EX) and old_us.is_unlocked("passive", mirror),
		"老档迁移：旧 owned 中的 Rare/Epic/渐进武器与护符全部保留不回收")
	_check(old_us.lock_info("weapon", FIRE).get("unlocked") == true
		and old_us.lock_info("weapon", FIRE).get("loadout_allowed") == false
		and old_us.lock_info("weapon", AXE_EX).get("loadout_allowed") == true,
		"老档迁移后 Rare 武器 unlocked=true 且 loadout_allowed=false，Uncommon 可整备")
	_check(int(old_m["unlocks"]["stats"]["unique_bosses"]) == 3 and int(old_m["unlocks"]["version"]) == 1,
		"老档迁移：career.bosses 回填 unique_bosses=3 且写 version=1")
	old_us.initialize(true)
	_check(old_us.is_unlocked("weapon", FIRE) and old_us.lock_info("weapon", FIRE).get("loadout_allowed") == false,
		"老档迁移幂等（重复 initialize 不回锁）")

	# 真实整备页老档 Rare 武器回退
	_reset_real_to_fresh()
	var lo = _duel.hud.loadout_screen
	_duel.selected_loadout.assign([FIRE, ICE_ST])
	lo._ensure_legal_selection()
	_check(_duel.selected_loadout.size() == 2 and not _duel.selected_loadout.has(FIRE)
		and not _duel.selected_loadout.has(ICE_ST) and _duel.selected_loadout.has(IRON)
		and _duel.selected_loadout.has(CINDER),
		"老档携带双 Rare 进入整备：自动安全回退为合法开局双 Common（%s）" % str(_duel.selected_loadout))


func _test_loadout_lock_contract() -> void:
	_reset_real_to_fresh()
	var us = _duel._unlock_system
	var lo = _duel.hud.loadout_screen
	lo.lock_info_provider = Callable(us, "lock_info")

	# 先达成 burn+boss 让 fire_sword 解锁（Rare 仅局内），并保留 AXE_EX 未解锁。
	us.meta["unlocks"]["stats"]["burn_applied"] = 10
	us.meta["unlocks"]["stats"]["boss_kills"] = 1
	us.evaluate_now()

	var li_locked: Dictionary = us.lock_info("weapon", AXE_EX)
	var keys_ok := li_locked.has("unlocked") and li_locked.has("loadout_allowed") \
		and li_locked.has("clue") and li_locked.has("progress") and li_locked.has("can_direct")
	_check(keys_ok and li_locked.get("unlocked") == false and String(li_locked["clue"]).length() > 0
		and String(li_locked["progress"]).length() > 0,
		"未解锁 lock_info 五字段齐全且含条件 clue 与进度 progress（%s）" % str(li_locked.get("progress")))

	# 列表包含未解锁卡与「局内获取」卡
	lo._enter_workbench("weapon")
	lo._fill_sub("weapon")
	var found_locked := false
	var found_inrun := false
	for c in lo.loadout_cards:
		if String(c["path"]) == AXE_EX and bool(c["locked"]):
			found_locked = true
		if String(c["path"]) == FIRE and String(c["badge"]) == "局内获取" and bool(c["locked"]):
			found_inrun = true
	_check(found_locked and found_inrun, "整备武器列表展示未解锁锁态卡与 Rare「局内获取」卡")

	# 未解锁 / 仅局内拒绝装备与双击；Common 正常装卸
	_duel.selected_loadout.assign([IRON, CINDER])
	lo._set_selection("weapon", AXE_EX, "equip")
	lo._on_card_double_click("weapon", AXE_EX)
	lo._set_selection("weapon", FIRE, "equip")
	lo._on_card_double_click("weapon", FIRE)
	_check(_duel.selected_loadout == [IRON, CINDER] or (
		_duel.selected_loadout.size() == 2 and _duel.selected_loadout[0] == IRON and _duel.selected_loadout[1] == CINDER),
		"未解锁项与 Rare 仅局内项经按钮/双击均不可装入开局配装")
	lo._set_selection("weapon", CINDER, "unequip")
	lo._set_selection("weapon", FROST_D, "equip")
	_check(_duel.selected_loadout.size() == 2 and _duel.selected_loadout.has(FROST_D),
		"已解锁 Common 武器 frost_dagger 可正常装卸")

	# 排序分组契约：已带 → u&la → u&!la → !u
	var sample := [AXE_EX, FIRE, FROST_D, IRON]
	var ordered: Array = LoadoutCatalogScript.sort_paths("weapon", sample, [IRON], Callable(us, "lock_info"))
	_check(ordered.size() == 4 and ordered[0] == IRON and ordered[1] == FROST_D and ordered[2] == FIRE and ordered[3] == AXE_EX,
		"排序口径：已带 → 已解锁可带 → 已解锁仅局内 → 未解锁（实测 %s）" % str(ordered.map(func(x): return String(x).get_file().get_basename())))

	# 详情分支：未解锁显示 clue + 进度；仅局内显示「局内获取」且仍保留武器属性详情
	var dl_lock: Array = LoadoutCatalogScript.detail_lines("weapon", AXE_EX, _duel, li_locked)
	var txt_lock := ""
	for l in dl_lock:
		txt_lock += String(l.get("text", "")) + "\n"
	_check(txt_lock.contains("未解锁") and txt_lock.contains(String(li_locked["clue"])) and txt_lock.contains("进度"),
		"未解锁详情含条件线索与进度文本")
	var dl_ir: Array = LoadoutCatalogScript.detail_lines("weapon", FIRE, _duel, us.lock_info("weapon", FIRE))
	var txt_ir := ""
	for l in dl_ir:
		txt_ir += String(l.get("text", "")) + "\n"
	_check(txt_ir.contains("局内获取") and txt_ir.contains("基础攻击"), "已解锁仅局内详情含「局内获取」说明与完整武器属性")


func _test_loot_filter_and_no_empty_slots() -> void:
	_reset_real_to_fresh()
	var us = _duel._unlock_system
	var lp = _duel._reward_system._loot

	var wc: Dictionary = lp.candidates("shop", 1, {"category": "weapon"})
	var witems: Array = wc.get("items", [])
	var wleak := false
	for p in witems:
		if not us.is_unlocked("weapon", String(p)):
			wleak = true
	_check(not witems.is_empty() and not wleak, "新档普通掉落武器池非空且全部已解锁（候选 %d）" % witems.size())

	var cc: Dictionary = lp.candidates("shop", 1, {"category": "passive"})
	var citems: Array = cc.get("items", [])
	var cleak := false
	for p in citems:
		if not us.is_unlocked("passive", String(p)):
			cleak = true
	_check(not citems.is_empty() and not cleak, "新档普通掉落护符池非空且全部已解锁（候选 %d）" % citems.size())

	var raw_pool = LootPoolScript.new(null)
	var raw_items: Array = raw_pool.candidates("shop", 1, {"category": "weapon"}).get("items", [])
	var ig_items: Array = lp.candidates("shop", 1, {"category": "weapon", "ignore_unlocks": true}).get("items", [])
	_check(raw_items.size() > witems.size() and ig_items.size() > witems.size(),
		"护栏有效：LootPool.new(null) 与 ignore_unlocks=true 均不按解锁过滤（%d/%d > %d）" % [raw_items.size(), ig_items.size(), witems.size()])

	# Rare fire_sword 解锁前后在 shop 候选池中的进出（其 source_tags 含 shop）
	var before_has := false
	for p in lp.candidates("shop", 2, {"category": "weapon"}).get("items", []):
		if String(p) == FIRE:
			before_has = true
	us.meta["unlocks"]["stats"]["burn_applied"] = 10
	us.meta["unlocks"]["stats"]["boss_kills"] = 1
	us.evaluate_now()
	var after_has := false
	for p in lp.candidates("shop", 2, {"category": "weapon"}).get("items", []):
		if String(p) == FIRE:
			after_has = true
	_check(not before_has and after_has, "Rare fire_sword 未解锁不进池，解锁后正常进入局内候选池")

	# 商店阶梯防空槽：跨品质/类别压力采样 60 次（含极端品质组合），每格必出已解锁非信物物品
	var empty_cells := 0
	var shop_leak := 0
	var total_cells := 0
	var tiers := ["common", "uncommon", "rare", "epic"]
	for it in range(60):
		var act := 1 + (it % 3)
		var ts: Array = []
		var cats: Array = []
		for j in range(4):
			ts.append(tiers[(it + j) % 4])
			cats.append("weapon" if j % 2 == 0 else "passive")
		var slots: Array = lp.roll_ladder(act, ts, {"categories": cats})
		total_cells += 4
		if slots.size() != 4:
			empty_cells += 4
		for s in slots:
			var sd: Dictionary = s
			var path := String(sd.get("path", ""))
			if not bool(sd.get("ok")) or path == "":
				empty_cells += 1
			else:
				var kind := "weapon" if path.begins_with("res://resources/weapon_templates/") else ("passive" if path.begins_with("res://resources/charms/") else "")
				if kind != "" and not path.ends_with("_relic.tres") and not us.is_unlocked(kind, path):
					shop_leak += 1
	_check(empty_cells == 0, "解锁过滤下商店阶梯 60 组×4 格零空槽（空格数 %d）" % empty_cells)
	_check(shop_leak == 0, "商店阶梯出货零未解锁泄漏（泄漏 %d）" % shop_leak)

	# 高层品质强制阶梯：全 rare/epic 武器格在初始仅 Common 解锁下也不出空槽（回退到合法已解锁层/类别）
	var hard: Array = lp.roll_ladder(1, ["epic", "rare", "epic", "rare"], {"categories": ["weapon", "weapon", "weapon", "weapon"]})
	var hard_ok := hard.size() == 4
	for h in hard:
		if not bool((h as Dictionary).get("ok")) or String((h as Dictionary).get("path", "")) == "":
			hard_ok = false
	_check(hard_ok, "全 Rare/Epic 武器阶梯格在初始仅 Common 解锁时防空槽兜底有效")

	# 战后奖励槽位：构筑/补给不报错且武器候选已解锁
	var rs = _duel._reward_system
	var orig_room_idx: int = _duel.room_index
	var slot_ok := true
	for k in range(20):
		var sr: Array = rs.roll_slot_rewards("normal")
		if sr.size() != 2:
			slot_ok = false
		for si in range(sr.size()):
			var ch = sr[si]
			if String(ch.id) == "weapon":
				var pl: Dictionary = rs.payload_at(si)
				if String(pl.get("kind", "")) == "weapon" and pl.get("path", "") != "" \
						and not us.is_unlocked("weapon", String(pl["path"])):
					slot_ok = false
	_duel.room_index = orig_room_idx
	_check(slot_ok, "战后补给/构筑槽 20 次生成完整且不吐未解锁武器")

	# 事件候选池过滤：武器池全部已解锁；护符抽取 100 次均命中已解锁项
	var er = EventRuntimeScript.new(_duel)
	var epool: Array = er._weapon_pool(1, false)
	var eok := not epool.is_empty()
	for p in epool:
		if not us.is_unlocked("weapon", String(p)):
			eok = false
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	for i in range(100):
		var cp: String = er._pick_charm(1, rng)
		if cp != "" and not us.is_unlocked("passive", cp):
			eok = false
	_check(eok and epool.size() > 0, "事件 _weapon_pool 与 _pick_charm 均走同一解锁过滤且无死池")

	# Boss 主题池豁免：新档（仅 4 初始武器 + 2 初始护符，装备 IRON+CINDER）抽所有 ACT1 主题 Boss 均出主题武器且无 boss_empty
	_reset_real_to_fresh()
	_duel.selected_loadout.assign([IRON, CINDER])
	var unlocks_before: Dictionary = _duel.meta["unlocks"].duplicate(true)
	var boss_ok := true
	var saw_locked_theme := false
	var checked_bosses := 0
	for r in _duel.ALL_ROOMS:
		if String(r.kind) != "boss" or int(r.act) != 1 or bool(r.final_boss) or (r.boss_reward_weapons as Array).is_empty():
			continue
		checked_bosses += 1
		for _try in range(8):
			var bc: Array = rs.roll_boss_rewards(r)
			var got_theme_w := false
			var got_empty := false
			for c in bc:
				var ckind := String(c.get("kind", ""))
				if ckind == "boss_empty":
					got_empty = true
				elif ckind == "boss_weapon":
					got_theme_w = true
					var tp := String(c.get("path", ""))
					if not (r.boss_reward_weapons as Array).has(tp):
						boss_ok = false
					if not us.is_unlocked("weapon", tp):
						saw_locked_theme = true
			if not got_theme_w or got_empty:
				boss_ok = false
	# 普通商店与战后槽位仍严格过滤未解锁；局内抽取本身不推进局外解锁进度
	var shop_after: Array = lp.candidates("shop", 1, {"category": "weapon"}).get("items", [])
	var shop_still_filtered := not shop_after.is_empty()
	for p in shop_after:
		if not us.is_unlocked("weapon", String(p)):
			shop_still_filtered = false
	_duel.room_index = 0
	var post_boss_slot_ok := true
	for _k in range(12):
		rs.roll_slot_rewards("normal")
		for si in range(2):
			var pl: Dictionary = rs.payload_at(si)
			if String(pl.get("kind", "")) == "weapon" and String(pl.get("path", "")) != "" \
					and not us.is_unlocked("weapon", String(pl["path"])):
				post_boss_slot_ok = false
	_duel.room_index = orig_room_idx
	_check(checked_bosses > 0 and boss_ok and saw_locked_theme,
		"新档装备 iron+cinder 抽 %d 个 ACT1 Boss 共 %d 次：均产出主题武器、零 boss_empty 且实际命中未解锁主题武器" % [checked_bosses, checked_bosses * 8])
	_check(shop_still_filtered and post_boss_slot_ok and _duel.meta["unlocks"] == unlocks_before,
		"Boss 豁免后普通商店/战后奖励仍严格过滤未解锁项，且局内主题抽取不改写 UnlockSystem 局外进度")

	# 文案与 Demo 白名单边界
	var dl_nd: Array = LoadoutCatalogScript.detail_lines("weapon", AXE_EX, _duel,
		{"unlocked": false, "loadout_allowed": false, "clue": "测试线索", "progress": "0/1", "can_direct": false})
	var dl_cd: Array = LoadoutCatalogScript.detail_lines("weapon", AXE_EX, _duel,
		{"unlocked": false, "loadout_allowed": false, "clue": "测试线索", "progress": "0/1", "can_direct": true})
	var txt_nd := ""
	for l in dl_nd:
		txt_nd += String(l.get("text", "")) + "\n"
	var txt_cd := ""
	for l in dl_cd:
		txt_cd += String(l.get("text", "")) + "\n"
	_check(not txt_nd.contains("下一单") and not txt_nd.contains("定向解封") and txt_cd.contains("下一单"),
		"未解锁详情仅在 can_direct=true 时显示定向解封，can_direct=false 不含「下一单」占位文案")

	var demo_cfg = _duel.demo_config
	var prev_enabled: bool = bool(demo_cfg.enabled)
	demo_cfg.enabled = true
	var lo = _duel.hud.loadout_screen
	var dw: Array = lo._display_catalog("weapon")
	var dp: Array = lo._display_catalog("passive")
	demo_cfg.enabled = prev_enabled
	var dw_ok := not dw.is_empty() and dw.has(IRON) and not dw.has(CINDER)
	for p in dw:
		if not demo_cfg.weapon_pool.has(String(p)):
			dw_ok = false
	var dp_ok := not dp.is_empty()
	for p in dp:
		if not demo_cfg.charm_pool.has(String(p)) and not demo_cfg.consumable_pool.has(String(p)):
			dp_ok = false
	_check(dw_ok and dp_ok,
		"demo_active 开启时 _display_catalog(weapon/passive) 严格过滤白名单外项（weapon=%d passive=%d）" % [dw.size(), dp.size()])


func _test_zero_global_rng() -> void:
	_reset_real_to_fresh()
	var us = _duel._unlock_system
	seed(987654321)
	var baseline: Array = []
	for i in range(12):
		baseline.append(randi())
	seed(987654321)
	for p in U.catalog_paths("weapon"):
		us.is_unlocked("weapon", p)
		us.lock_info("weapon", p)
		LoadoutCatalogScript.sort_paths("weapon", U.catalog_paths("weapon"), [IRON], Callable(us, "lock_info"))
	for p in U.catalog_paths("passive"):
		us.lock_info("passive", p)
	us.record_status_applied("poison", 3)
	us.record_armor_break()
	us.record_blocked(5)
	us.on_turn_settled({"triple": true})
	us.on_battle_won(_sample_room("normal", 1))
	var after: Array = []
	for i in range(12):
		after.append(randi())
	_check(baseline == after, "查询 / 排序 / 统计推进 / 触发解锁前后全局 RNG 序列逐位一致")
