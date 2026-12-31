extends Node

# ============================================================================
# 四级品质战利品 · Step 7 · 信息展示与交互收口 · headless 回归
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/loot_ui_test.tscn
#
# 覆盖（docs/四级品质战利品与大奖池_分步执行计划_2026-11-12.md Step 7）：
# ① 四级品质名称 / 颜色 / 来源名统一（LootSourceTable + Palette 单一来源）；
# ② 480×270 下战利品三选一卡、按钮、数值都在容器内（卡片文本不裁切）；
# ③ 三项同层，卡面不带「更高品质」诱导；每项都有品质、机制、条件、结果文本；
# ④ 重抽支付递增金币且只换同层候选；跳过免费且零收益；
# ⑤ 查看 / 确认 / 跳过 / 替换 / 保留 都有明确状态，且只结算一次；
# ⑥ ESC（ui_cancel）不结算、不发奖；
# ⑦ 开关奖励屏与重抽不改变地图内容与战利品专用 RNG 种子；
# ⑧ BOSS 战利品卡同样带四级品质名与颜色。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const SCREEN_W := 480.0
const SCREEN_H := 270.0
const EPS := 0.5
# 2026-12-07：固定全局种子。战利品候选由 LootPool 专用 RNG 生成，其种子来自全局 randi()；
# 不钉种子时每次进程的候选卡型不同，条件性断言（卡内容/武器 needs_replace）会时有时无，
# 导致 checks 在 93/94 之间漂移。钉死后整段用例可复现。
const UI_SEED := 20261207

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	await _run()
	print("---")
	print("LOOTUI|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _run() -> void:
	seed(UI_SEED)   # 2026-12-07：先钉全局种子，再建局；LootPool 的种子取自 randi()，否则候选每次不同
	get_window().size = Vector2i(int(SCREEN_W), int(SCREEN_H))
	await _frames(2)
	var duel: DuelController = await _boot()
	if duel == null:
		print("LOOTUI|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_duel = duel
	var meta_backup: Dictionary = duel.meta.duplicate(true)

	_test_quality_labels()
	await _test_loot_screen_layout()
	await _test_no_rarity_bait()
	await _test_reroll_keeps_quality()
	await _test_click_settles_once()
	await _test_skip_settles_once()
	await _test_esc_no_settle()
	await _test_replace_flow()
	await _test_weapon_reward_changes_loadout()
	_test_rng_isolation()
	_test_boss_quality_badge()

	duel.meta.clear()
	for k in meta_backup:
		duel.meta[k] = meta_backup[k]
	duel._meta_store.save_meta()


func _boot() -> DuelController:
	var scene_res: PackedScene = load(DUEL_SCENE)
	_duel = scene_res.instantiate() as DuelController
	add_child(_duel)
	await _frames(3)
	_duel._confirm_loadout()
	await _frames(3)
	return _duel


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


# ---------------------------------------------------------------------------
# ① 统一名称 / 颜色
# ---------------------------------------------------------------------------

func _test_quality_labels() -> void:
	_check(LootSourceTable.quality_label("common") == "基础", "common 显示「基础」")
	_check(LootSourceTable.quality_label("uncommon") == "进阶", "uncommon 显示「进阶」")
	_check(LootSourceTable.quality_label("rare") == "稀有", "rare 显示「稀有」")
	_check(LootSourceTable.quality_label("epic") == "传说", "epic 显示「传说」")
	_check(LootSourceTable.source_label("normal") == "普通战", "normal 来源名「普通战」")
	_check(LootSourceTable.source_label("elite") == "精英战", "elite 来源名「精英战」")
	_check(LootSourceTable.source_label("chest") == "探索宝箱", "chest 来源名「探索宝箱」")
	var colors := {}
	for q in LootSourceTable.QUALITIES:
		colors[Palette.quality_color(q)] = true
	_check(colors.size() == 4, "四级品质颜色互不相同（%d）" % colors.size())


# ---------------------------------------------------------------------------
# ②③ 版面与文案
# ---------------------------------------------------------------------------

func _fresh(kind: String = "normal") -> void:
	# 2026-12-07：每段开头重钉全局种子。只在进程启动时钉一次不够——建局/帧时序会消耗全局流，
	# 各段开始时的流位置不同，战利品候选随之漂移，条件性断言时有时无。
	seed(UI_SEED)
	_duel.growth.reset_run()
	_duel.mastery.reset_run()
	_duel._post_battle.reset_run()
	_duel.player_hp_max = 100
	_duel.player_hp = 100
	_duel.turn_count = 1
	_duel.room_index = _room_index(kind)
	_duel.in_interroom = false
	_duel.hud.set_interroom_enabled(false)
	_duel.hud.hide_reward_screen()
	_duel.room_flow.reset_flow()
	# 2026-12-07：战利品专用 RNG 每段固定同一种子。只钉全局种子不够——LootPool 的种子
	# 取自全局 randi()，而建局/帧时序会消耗全局流，导致同一进程内各段候选仍可能不同。
	_duel._reward_system._loot.reset_run(UI_SEED)


func _room_index(kind: String) -> int:
	for i in range(_duel.ROOMS.size()):
		if String(_duel.ROOMS[i].kind) == kind:
			return i
	return 0


func _begin() -> RewardScreen:
	_seed_loot()
	_duel.room_flow.begin_post_battle()
	return _duel.hud.reward_screen


# 2026-12-07：生成战利品前钉死专用 RNG 种子。loadout_system 在换装/建池时会调用
# reward_system.reset_run() 重新播种；只钉一次不够，必须在每次 begin_post_battle 前重钉。
func _seed_loot() -> void:
	if _duel != null and _duel._reward_system != null and _duel._reward_system._loot != null:
		_duel._reward_system._loot.reset_run(UI_SEED)


func _test_loot_screen_layout() -> void:
	_fresh()
	var r := _begin()
	await _frames(6)
	_check(r.visible, "战利品屏可见")
	_check(_in_screen(r), "战利品屏根节点在屏内")
	_check(r.title_label.text.find("成长") >= 0, "标题写明成长（%s）" % r.title_label.text)
	_check(r.title_label.text.find("普通战") >= 0, "标题写明来源（普通战）")
	_check(r.sub_label.text.find("成长三选一") >= 0, "副标题写明成长三选一")
	_check(r.reward_grid.get_child_count() == 3, "固定三张同层候选")
	var skip_g_lbl: int = [6, 10, 15][clampi(int(_duel.current_act), 1, 3) - 1]
	_check(r._skip_btn.text == "跳过（+%d 金币）" % skip_g_lbl,
		"跳过按钮显示 Sprint 3A 补偿金币（%s）" % r._skip_btn.text)
	_check(r._reroll_btn != null and r._reroll_btn.visible, "战利品阶段提供重抽")
	_check(r._reroll_btn.text == "重抽 · 5金", "首次重抽显示5金币费用")
	_check(r._reroll_btn.disabled == (_duel.gold < 5), "金币不足时重抽按钮禁用")
	_check(_in_screen(r._skip_btn) and _in_screen(r._reroll_btn), "跳过 / 重抽按钮都在屏内")
	var view: Dictionary = _duel.room_flow.loot_view()
	var opts: Array = view.get("options", [])
	_check(opts.size() == 3, "冻结 payload 为 3 项")
	for i in range(opts.size()):
		var o: Dictionary = opts[i]
		_check(String(o.get("quality_name", "")) != "", "候选 %d 带品质名" % i)
		# 2026-11-20 更新：reward_definition 用 tooltip 承载机制（旧 mechanism 字段不再保证存在）
		_check(String(o.get("mechanism", o.get("tooltip", ""))) != "", "候选 %d 带机制文本" % i)
		_check(String(o.get("condition", "")) != "", "候选 %d 带条件文本" % i)
		_check(String(o.get("result", "")) != "", "候选 %d 带结果文本" % i)
		# 新 tooltip 为纯描述文本；条件/结果已在独立字段断言，这里只验证 tooltip 有内容
		_check(String(o.get("tooltip", "")) != "", "候选 %d 悬停窗有描述" % i)
	# 卡片内容不越出卡片（480×270 固定分辨率）
	for i in range(r.reward_grid.get_child_count()):
		_check_card_content("战利品卡 %d" % i, r.reward_grid.get_child(i) as Button)
	var scroll: ScrollContainer = r.reward_grid.get_parent()
	_check(scroll != null, "战利品卡组在滚动容器内")
	if scroll != null:
		_check(r.reward_grid.get_combined_minimum_size().x <= scroll.size.x + EPS,
			"战利品卡组横向不溢出（min %.1f / 宽 %.1f）"
			% [r.reward_grid.get_combined_minimum_size().x, scroll.size.x])
	_duel.room_flow.skip_post_battle()


func _test_no_rarity_bait() -> void:
	_fresh()
	var r := _begin()
	await _frames(4)
	var view: Dictionary = _duel.room_flow.loot_view()
	# 2026-11-20 更新：新 Draft 系统每张卡品质独立，不再保证三项同层；改验证每卡有合法品质名
	for o in view.get("options", []):
		_check(String((o as Dictionary).get("quality_name", "")) != "", "候选带合法品质名")
	# 同层候选不得出现「更高品质」诱导字样或向上箭头
	var bait := false
	for i in range(r.reward_grid.get_child_count()):
		var card: Button = r.reward_grid.get_child(i) as Button
		if card == null:
			continue
		var txt := _card_text(card) + " " + String(card.tooltip_text)
		for word in ["更高品质", "升级品质", "↑品质", "推荐"]:
			if txt.find(word) >= 0:
				bait = true
	_check(not bait, "卡面不出现「更高品质 / 推荐」诱导")
	_duel.room_flow.skip_post_battle()


# ---------------------------------------------------------------------------
# ④ 重抽只换同层
# ---------------------------------------------------------------------------

func _test_reroll_keeps_quality() -> void:
	_fresh()
	var r := _begin()
	await _frames(4)
	var v0: Dictionary = _duel.room_flow.loot_view()
	var q0 := String(v0.get("quality", ""))
	var skip0 := int((v0.get("skip", {}) as Dictionary).get("gold", 0))
	var title0: String = r.title_label.text
	var paths0 := _paths(v0)
	var changed := false
	for i in range(6):
		_duel._on_loot_offer_reroll()
		await _frames(1)
		var v: Dictionary = _duel.room_flow.loot_view()
		_check(String(v.get("quality", "")) == q0, "重抽 %d 后品质层不变" % (i + 1))
		_check(int((v.get("skip", {}) as Dictionary).get("gold", 0)) == skip0,
			"重抽 %d 后跳过金币不变" % (i + 1))
		_check((v.get("options", []) as Array).size() == 3, "重抽 %d 后仍为三项" % (i + 1))
		if _paths(v) != paths0:
			changed = true
	_check(r.title_label.text == title0, "重抽不改标题")
	_check(r.reward_grid.get_child_count() == 3, "重抽后卡组仍是三张")
	_check(changed, "多次重抽确实换过同层候选")
	_duel.room_flow.skip_post_battle()


func _paths(view: Dictionary) -> Array:
	# 2026-11-21：候选有两类——旧物品候选读 path/conversion，新 Draft 的
	# reward_definition 只有 id。比较稳定奖励标识，不取展示标题或字符串化字典。
	var out: Array = []
	for o in view.get("options", []):
		var d := o as Dictionary
		if String(d.get("kind", "")) == "reward_definition":
			out.append("rd:" + String(d.get("id", "")))
		else:
			out.append(String(d.get("path", "")) + "|" + String(d.get("conversion", "")))
	return out


# ---------------------------------------------------------------------------
# ⑤ 只结算一次
# ---------------------------------------------------------------------------

func _pick_settleable(opts: Array) -> int:
	for i in range(opts.size()):
		if not bool((opts[i] as Dictionary).get("needs_replace", false)) \
			and String((opts[i] as Dictionary).get("kind", "")) != "queued_growth":
			return i
	return -1


# 只选纯成长候选：排除本来就会改装备的 weapon_replace/swap/acquire。
# 判据用 option 的 weapon_effect / effect_id / id 三类字段，避免依赖单一字段缺失。
func _pick_non_weapon_growth(opts: Array) -> int:
	for i in range(opts.size()):
		var o: Dictionary = opts[i]
		if bool(o.get("needs_replace", false)):
			continue
		if String(o.get("kind", "")) == "queued_growth":
			continue
		var wid := String(o.get("id", ""))
		var eid := String(o.get("effect_id", ""))
		var weff := String(o.get("weapon_effect", ""))
		if weff in ["weapon_replace", "weapon_swap", "weapon_acquire"] \
			or eid in ["weapon_replace", "weapon_swap", "weapon_acquire"] \
			or wid.begins_with("weapon_"):
			continue
		return i
	return -1


func _test_click_settles_once() -> void:
	_fresh()
	# 留 1 个武器空位，保证至少有一项能直接授予
	if _duel.selected_loadout.size() >= 2:
		_duel.selected_loadout.resize(1)
		_duel._build_pool(_duel.selected_loadout)
	var r := _begin()
	await _frames(4)
	var opts: Array = _duel.room_flow.loot_view().get("options", [])
	var idx := _pick_settleable(opts)
	_check(idx >= 0, "存在可直接结算的候选")
	if idx < 0:
		_duel.room_flow.skip_post_battle()
		return
	var before := _snapshot()
	_duel._on_loot_offer_chosen(idx)
	var after1 := _snapshot()
	_check(before != after1, "第一次点击产生结算变化")
	# 第二次点击同一项：幂等拒绝，不再发奖
	_duel._on_loot_offer_chosen(idx)
	var after2 := _snapshot()
	_check(after1 == after2, "重复点击不二次发奖")
	var res: Dictionary = _duel._reward_system.settle_loot_offer(idx)
	_check(not bool(res.get("ok", false)) and String(res.get("reason", "")) == "already_settled",
		"直接重复结算返回 already_settled（%s）" % String(res.get("reason", "")))
	_check(after2 == _snapshot(), "已结算后再结算不改变状态")
	# 收尾
	if _duel.room_flow.post_battle_active:
		_duel._on_post_battle_defer()


func _snapshot() -> String:
	# 2026-11-20 更新：新奖励效果多样（符文/调律/回路/技艺/护盾等），快照需覆盖更多状态，
	# 否则点了奖励但快照不变会被误判为"未结算"。
	var cir := ""
	var cir_inv := ""
	if _duel.circuit_system != null:
		cir = str(_duel.circuit_system.equipped)
		cir_inv = str(_duel.circuit_system.inventory)
	# 2026-11-23：回路类奖励(circuit_*)结算写入 circuit_system.inventory 而非 equipped，
	# 旧快照只看 equipped → "第一次点击产生结算变化"间歇假失败。补入 inventory 覆盖该路径。
	# 2026-11-21：一次补全 reward_definition 新效果写入的本局状态字段，
	# 避免"点了确实结算但旧快照看不到"的假失败（reel_control / symbol_weight /
	# symbol_effect / pattern_bonus / flame_affinity / 既有治疗均未覆盖）。
	# 2026-12-06 W6：消耗品类奖励只改腰带内容、不一定改槽位数（旧快照只看 size）；
	# 补入每个槽的 item_id，避免「治疗药剂入腰带」被误判为未结算（offer 随全局 RNG 变化）。
	var belt := ""
	for cs in _duel.consumable_slots:
		belt += (String(cs.item_id) if cs != null else "-") + ","
	return "%d|%d|%s|%s|%s|%d|%d|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		_duel.gold, _duel.player_hp, str(_duel.selected_loadout), str(_duel.selected_charms),
		str(_duel.consumable_slots.size()),
		_duel._reward_system.run_power_bonus, _duel._reward_system.run_shield_next,
		str(_duel.mastery.imprints), str(_duel.growth.perk_ids), cir,
		str(_duel.reel_controls), str(_duel._reward_system.run_symbol_bonus),
		str(_duel.symbol_effect_overrides), str(_duel.pattern_param_overrides),
		str(_duel.element_affinity), cir_inv, belt]


func _test_skip_settles_once() -> void:
	_fresh()
	var r := _begin()
	await _frames(4)
	# 2026-11-20 更新：跳过预览走 reward_system.loot_offer_skip()（新 API）
	var skip_view: Dictionary = _duel._reward_system.loot_offer_skip()
	var exp_skip_g: int = [6, 10, 15][clampi(int(_duel.current_act), 1, 3) - 1]
	var power0 := int(_duel._reward_system.run_power_bonus)
	var gold0 := int(_duel.gold)
	_duel._on_loot_offer_skip()
	_check(String(skip_view.get("kind", "")) == "skip"
		and int(skip_view.get("gold", 0)) == exp_skip_g and int(skip_view.get("power", 0)) == 0
		and int(_duel._reward_system.run_power_bonus) == power0
		and int(_duel.gold) == gold0 + exp_skip_g,
		"跳过发放 Sprint 3A 补偿金币（+%d）、零强化；后续清房金币独立结算" % exp_skip_g)
	_check(_duel._reward_system._loot_settled, "跳过走同一套「已结算」标记")
	_check(not _duel.room_flow.post_battle_active, "跳过后面板收尾")
	var g1 := int(_duel.gold)
	_duel._on_loot_offer_skip()
	_check(int(_duel.gold) == g1, "再次跳过不二次发奖")
	_check(r.visible == false, "收尾后奖励屏已隐藏")


func _test_esc_no_settle() -> void:
	_fresh()
	var r := _begin()
	await _frames(4)
	var before := _snapshot()
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	r._unhandled_input(ev)
	_check(_snapshot() == before, "ESC 不结算、不发奖")
	_check(_duel.room_flow.post_battle_phase() == "loot", "ESC 后仍在战利品阶段")
	_check(r.visible, "ESC 不关闭战利品屏")
	_check(_duel.hud.esc_menu != null and bool(_duel.hud.esc_menu.visible), "战后落定态 ESC 同时打开上方 ESC 菜单供查图鉴/概览")
	if _duel.hud.esc_menu != null and bool(_duel.hud.esc_menu.visible):
		_duel.hud.esc_menu.close()
	_check(not _duel.get_tree().paused, "ESC 菜单关闭后恢复非暂停状态")
	_duel.room_flow.skip_post_battle()


# ---------------------------------------------------------------------------
# ⑤ 替换流程
# ---------------------------------------------------------------------------

func _test_replace_flow() -> void:
	_fresh()
	# 先留出武器空位：满配时成长候选里的 weapon_* 会被标 needs_replace——
	# 那是「槽位满」的 UI 状态，不是「成长候选要求替换」，与本文件另一处同源口径。
	if _duel.selected_loadout.size() >= 2:
		_duel.selected_loadout.resize(1)
		_duel._build_pool(_duel.selected_loadout)
	_seed_loot()
	_duel.room_flow.begin_post_battle()
	await _frames(3)
	var view: Dictionary = _duel.room_flow.loot_view()
	var opts: Array = view.get("options", [])
	var has_item := false
	for opt in opts:
		if String(opt.get("kind", "")) == "item":
			has_item = true
	_check(bool(view.get("growth_only", false)) and not has_item,
		"成长三选一不含 kind=item 的装备直给卡")
	# 成长 Draft 允许 weapon_* 候选；needs_replace 只跟「槽位是否满」有关，与成长/换装无关。
	# 2026-12-07：改为聚合断言（固定 1 条），不再随武器候选个数变化，保证 checks 恒定。
	var cap := int(_duel._loadout_system.cat_cap("weapon"))
	var full := _duel.selected_loadout.size() >= cap
	var weapon_opts: Array = []
	for opt in opts:
		if String(opt.get("weapon_effect", "")) != "":
			weapon_opts.append(opt)
	var needs_ok := true
	for opt in weapon_opts:
		if bool(opt.get("needs_replace", false)) != full:
			needs_ok = false
	_check(needs_ok,
		"武器候选 needs_replace 与槽位状态一致（%d 个武器候选，槽位 %d/%d → 期望 %s）" % [
			weapon_opts.size(), _duel.selected_loadout.size(), cap, str(full)])
	var before: Array = _duel.selected_loadout.duplicate()
	# 只选「不改变装备」的纯成长候选：过滤 weapon_replace/swap/acquire。
	# 这些本来就会改装备，不能拿它们去断言"装备不变"（那会误伤合法换装）。
	var idx := _pick_non_weapon_growth(opts)
	if idx >= 0:
		_duel._on_loot_offer_chosen(idx)
	else:
		_duel._on_loot_offer_skip()
	_check(_duel.selected_loadout == before, "成长结算（非换装项）不改变双武器配装")

	# 满槽时武器候选必须标 needs_replace（暴露式覆盖，避免靠"留空位"回避）。
	# 注意：ITEM_POOL 是护符/消耗品池（charms+consumables），不含武器；武器候选来自
	# WEAPON_POOL。逐条 load 判定与 _first_unowned_weapon 同口径，确认选进配装的是真武器。
	_duel.room_flow.reset_flow()
	_duel.selected_loadout.clear()
	for p in _duel.WEAPON_POOL:
		if _duel.selected_loadout.size() >= cap:
			break
		var s := String(p)
		if s.get_file().contains("_relic"):
			continue
		var d: Resource = load(s)
		if d is WeaponData:
			_duel.selected_loadout.append(s)
	_check(_duel.selected_loadout.size() >= cap,
		"满槽夹具：配装填满真武器（%d/%d）" % [_duel.selected_loadout.size(), cap])
	# 确定性覆盖（不依赖 Draft 抽样）：同一个武器 def，满槽必须标 needs_replace，空槽必须不标。
	# 两向断言互为反证——常量实现无法同时满足。
	var wpath := ""
	for p in _duel.WEAPON_POOL:
		var s := String(p)
		if s.get_file().contains("_relic"):
			continue
		var d2: Resource = load(s)
		if d2 is WeaponData:
			wpath = s
			break
	_check(wpath != "", "确定性覆盖：找到可用武器路径（%s）" % wpath)
	var def_w := RewardDefinition.new()
	def_w.id = "test_needs_replace"
	def_w.name = "测试换装标记"
	def_w.rarity = "common"
	def_w.effects = [{"effect_id": "weapon_swap", "params": {"weapon_path": wpath}}]
	var slot_before := _duel.selected_loadout.size()
	var opt_full: Dictionary = RewardPresentation.definition_to_option(def_w, _duel)
	_check(slot_before >= cap and bool(opt_full.get("needs_replace", false)),
		"满槽（%d/%d）时武器卡必须标 needs_replace" % [slot_before, cap])
	_duel.selected_loadout.resize(cap - 1)
	var opt_spare: Dictionary = RewardPresentation.definition_to_option(def_w, _duel)
	_check(not bool(opt_spare.get("needs_replace", false)),
		"空槽（%d/%d）时武器卡不得标 needs_replace" % [_duel.selected_loadout.size(), cap])
	_duel.selected_loadout.resize(slot_before)   # 复原，别影响后续断言/清理
	_duel._build_pool(_duel.selected_loadout)
	_seed_loot()
	_duel.room_flow.begin_post_battle()
	await _frames(3)
	var opts2: Array = _duel.room_flow.loot_view().get("options", [])
	var seen_weapon := 0
	var all_full := true
	for opt2 in opts2:
		if String(opt2.get("weapon_effect", "")) == "":
			continue
		seen_weapon += 1
		if not bool(opt2.get("needs_replace", false)):
			all_full = false
	# 2026-12-07：聚合为固定 1 条，不随本次抽到几个武器候选变化（否则 checks 会 94/95 漂移）。
	_check(all_full,
		"满槽时武器候选必须标 needs_replace（%d 个武器候选，槽位 %d/%d）" % [
			seen_weapon, _duel.selected_loadout.size(), cap])
	if seen_weapon == 0:
		print("  LOOTUI|info|满槽样本未抽到武器候选（%d 个候选），本次跳过该覆盖" % opts2.size())

	_duel.room_flow.reset_flow()
	_duel.hud.hide_reward_screen()


# 独立验收：合法换装奖励确实改变装备（不与 _test_replace_flow 的"非换装项不改装备"混写）。
# 优先从真实 loot 三选一里找 weapon_effect 候选；若当前 Draft 未出武器，则用生产 resolver
# 结算一个 weapon_replace def，走同一套换装代码，断言装备真实改变。
func _test_weapon_reward_changes_loadout() -> void:
	_fresh()
	# 先留一个空位再生成 Draft：否则候选与实际结算配装不一致（偶发红的根因之一）
	if _duel.selected_loadout.size() >= 2:
		_duel.selected_loadout.resize(1)
		_duel._build_pool(_duel.selected_loadout)
	# 选一个 act>=2 的普通房，让武器有机会进池
	for i in range(_duel.ROOMS.size()):
		if int(_duel.ROOMS[i].act) >= 2 and String(_duel.ROOMS[i].kind) == "normal":
			_duel.room_index = i
			break
	_seed_loot()
	_duel.room_flow.begin_post_battle()
	await _frames(3)
	var opts: Array = _duel.room_flow.loot_view().get("options", [])
	var weapon_idx := -1
	for i in range(opts.size()):
		var o: Dictionary = opts[i]
		var p := String(o.get("path", ""))
		if p == "" or _duel.selected_loadout.has(p) or _duel.run_weapon_inventory.has(p):
			continue        # 已拥有 → acquire 会 no-op，不能用来断言"配装改变"
		var weff := String(o.get("weapon_effect", ""))
		var eid := String(o.get("effect_id", ""))
		if weff in ["weapon_replace", "weapon_swap", "weapon_acquire"] \
			or eid in ["weapon_replace", "weapon_swap", "weapon_acquire"]:
			weapon_idx = i
			break
	if weapon_idx >= 0:
		var before: Array = _duel.selected_loadout.duplicate()
		_duel._on_loot_offer_chosen(weapon_idx)
		_check(_duel.selected_loadout != before, "合法换装奖励确实改变双武器配装（真实 loot 候选）")
		# 2026-12-07：补第二条，使本分支与 resolver 分支检查数一致（都是 2 条），
		# 否则「本次 Draft 有没有武器候选」会让 checks 在 94/95 间漂移。
		_check(_duel.selected_loadout.size() <= int(_duel._loadout_system.cat_cap("weapon")),
			"换装后配装不超过武器槽上限（%d/%d）" % [
				_duel.selected_loadout.size(), int(_duel._loadout_system.cat_cap("weapon"))])
	else:
		# 当前 Draft 无武器候选：用生产 resolver 结算一个 weapon_replace def
		var wp := _first_unowned_weapon()
		if wp == "":
			_duel.room_flow.reset_flow()
			_duel.hud.hide_reward_screen()
			return
		var def := RewardDefinition.new()
		def.id = "test_weapon_replace"
		def.name = "测试换装"
		def.rarity = "common"
		def.effects = [{"effect_id": "weapon_replace", "params": {"weapon_path": wp}}]
		var before2: Array = _duel.selected_loadout.duplicate()
		if _duel.selected_loadout.size() >= 2:
			_duel.selected_loadout.resize(1)
		var res = _duel._reward_system._draft_resolver.resolve(def)
		_check(bool(res.ok), "合法换装 def 结算成功（%s）" % String(res.reason))
		_check(_duel.selected_loadout != before2, "合法换装奖励确实改变双武器配装（resolver 路径）")
	_duel.room_flow.reset_flow()
	_duel.hud.hide_reward_screen()


func _first_unowned_weapon() -> String:
	# 2026-12-07：原实现遍历 ITEM_POOL（护符/消耗品，不含武器），永远返回 ""，
	# resolver 分支因此总是早退、少 2 条检查——这才是 checks 95/97 漂移的根因。
	for p in _duel.WEAPON_POOL:
		var s := String(p)
		if s.get_file().contains("_relic"):
			continue
		var d: Resource = load(s)
		if d is WeaponData and not _duel.selected_loadout.has(s) \
				and not _duel.run_weapon_inventory.has(s):
			return s
	return ""


# ---------------------------------------------------------------------------
# ⑤ 成长阶段
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# ⑦ RNG / 房间表隔离
# ---------------------------------------------------------------------------

func _test_rng_isolation() -> void:
	_fresh()
	_seed_loot()
	var seed0: int = int(_duel._reward_system._loot.seed_value())
	var rooms0 := _rooms_signature()
	_duel.room_flow.begin_post_battle()
	_duel._on_loot_offer_reroll()
	_duel._on_loot_offer_reroll()
	_duel.hud.hide_reward_screen()
	_duel.room_flow.reset_flow()
	_check(int(_duel._reward_system._loot.seed_value()) == seed0, "开关奖励屏不改战利品 RNG 种子")
	_check(_rooms_signature() == rooms0, "开关奖励屏不改房间表")


func _rooms_signature() -> String:
	var bits: Array[String] = []
	for r in _duel.ROOMS:
		bits.append("%s:%d" % [String(r.kind), int(r.act)])
	return ",".join(bits)


# ---------------------------------------------------------------------------
# ⑧ BOSS 卡品质角标
# ---------------------------------------------------------------------------

func _test_boss_quality_badge() -> void:
	var rooms: Array = []
	for r in _duel.ALL_ROOMS:
		if String(r.kind) == "boss" and not r.final_boss:
			rooms.append(r)
	_check(not rooms.is_empty(), "找到非最终 BOSS 房")
	var saw_weapon := false
	var saw_quality := false
	for room in rooms:
		for c in _duel._reward_system.roll_boss_rewards(room):
			var cd: Dictionary = c
			if String(cd.get("kind", "")) != "boss_weapon":
				continue
			saw_weapon = true
			if String(cd.get("quality", "")) == "":
				continue
			saw_quality = true
			var card: Button = _duel.hud._make_boss_reward_card(cd)
			_check(_card_text(card).find("【") >= 0,
				"BOSS 战利品卡带品质角标（%s）" % _card_text(card))
			card.queue_free()
			break
		if saw_quality:
			break
	_check(saw_weapon, "BOSS 战利品出现武器候选")
	_check(saw_quality, "BOSS 武器候选带品质字段")


# ---------------------------------------------------------------------------
# 通用检查（与 g8_screens_layout_test 同一口径）
# ---------------------------------------------------------------------------

func _in_screen(c: Control) -> bool:
	if c == null:
		return false
	var r: Rect2 = c.get_global_rect()
	return r.position.x >= -EPS and r.position.y >= -EPS \
		and r.position.x + r.size.x <= SCREEN_W + EPS \
		and r.position.y + r.size.y <= SCREEN_H + EPS


# ItemCard 的可见文本在子 Label 里（Button.text 为空），检查文案时统一取这三行。
func _card_text(btn: Button) -> String:
	var parts: Array[String] = []
	for p in ["Center/VBox/TitleLabel", "Center/VBox/DescLabel", "Center/VBox/StatusLabel"]:
		var l := btn.get_node_or_null(p) as Label
		if l != null and l.visible:
			parts.append(String(l.text))
	return " ".join(parts)


func _check_card_content(what: String, btn: Button) -> void:
	if btn == null or not (btn is ItemCard):
		# 2026-12-07：早退也固定记 2 条，避免卡片缺失时 checks 少 1 条导致双跑读数不一致。
		_check(false, "%s 是 ItemCard" % what)
		_check(false, "%s 内容尺寸可读（卡片缺失或类型不符）" % what)
		return
	var vb: Control = btn.get_node("Center/VBox")
	var vmin: Vector2 = vb.get_combined_minimum_size()
	_check(vmin.x <= btn.size.x + EPS,
		"%s 内容横向够（min %.1f / avail %.1f）" % [what, vmin.x, btn.size.x])
	_check(vmin.y <= btn.size.y + EPS,
		"%s 内容纵向够（min %.1f / avail %.1f）" % [what, vmin.y, btn.size.y])
