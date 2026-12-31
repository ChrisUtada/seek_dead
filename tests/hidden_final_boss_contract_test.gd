extends Node

# Sprint 6A 隐藏终局首领解锁与首领图鉴 · 契约测试
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/hidden_final_boss_contract_test.tscn
# 默认 node 与 SEEK_DEAD_LEGACY_NODES=1 legacy 双模式均通过（内部显式构造两套模式夹具）。

const DuelScene := preload("res://scenes/duel/duel.tscn")
const RunNodesScript = preload("res://scripts/systems/run_nodes.gd")
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const CodexPanelScript = preload("res://scripts/ui/codex_panel.gd")
const HERO := "res://resources/rooms/hero_shadow.tres"
const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SHORT := "res://resources/weapon_templates/short_sword.tres"

var _checks := 0
var _fails := 0


func _ready() -> void:
	SaveSystem.reset_lobby_data()
	seed(20261231)
	await test_set_and_legacy_compat()
	await test_pick_boss_unbeaten_priority()
	await test_node_flow_normal_ending_and_12th_unlock()
	await test_linear_flow_normal_ending_and_12th_unlock()
	var dc: DuelController = await _make_duel()
	test_codex_entries_and_privacy(dc)
	await test_codex_panel_layout(dc)
	test_zero_global_rng(dc)
	await _free_duel(dc)

	SaveSystem.reset_lobby_data()
	RUN_SAVE.clear_save()
	var verdict := "PASS" if _fails == 0 else "FAIL"
	print("HFB|RESULT %s (checks=%d fails=%d)" % [verdict, _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("HFB|PASS|" + msg)
	else:
		_fails += 1
		print("HFB|FAIL|" + msg)


# ---------------- 辅助 ----------------

func _make_duel() -> DuelController:
	SaveSystem.reset_lobby_data()
	RUN_SAVE.clear_save()
	var d := DuelScene.instantiate() as DuelController
	add_child(d)
	await get_tree().process_frame
	await get_tree().process_frame
	d.demo_config.enabled = false
	if d.reel_system != null and d.reel_system.get("_timer") != null:
		d.reel_system._timer.stop()
	d.selected_loadout.assign([IRON, SHORT])
	d.selected_skills.clear()
	d.selected_charms.clear()
	d._confirm_loadout()
	d.hud.relic_ceremony_enabled = false
	await get_tree().process_frame
	return d


func _free_duel(d: DuelController) -> void:
	if d == null:
		return
	if d.reel_system != null and d.reel_system.get("_timer") != null:
		d.reel_system._timer.stop()
	remove_child(d)
	d.queue_free()
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	RUN_SAVE.clear_save()


func _set_defeated_regular(d: DuelController, paths: Array) -> void:
	var arr: Array[String] = []
	for p in paths:
		var sp := String(p)
		if not arr.has(sp):
			arr.append(sp)
	d._career._bosses.assign(arr)
	d._career._write()
	var u = d.meta.get("unlocks", {})
	var ud: Dictionary = u if u is Dictionary else {}
	var sd = ud.get("stats", {})
	var st: Dictionary = sd if sd is Dictionary else {}
	st["boss_ids"] = []
	u = ud
	u["stats"] = st
	d.meta["unlocks"] = u


func _set_unlock_boss_ids(d: DuelController, ids: Array) -> void:
	var u = d.meta.get("unlocks", {})
	var ud: Dictionary = u if u is Dictionary else {}
	var sd = ud.get("stats", {})
	var st: Dictionary = sd if sd is Dictionary else {}
	st["boss_ids"] = ids.duplicate()
	ud["stats"] = st
	d.meta["unlocks"] = ud


func _set_stat(d: DuelController, key: String, val: int) -> void:
	var u = d.meta.get("unlocks", {})
	var ud: Dictionary = u if u is Dictionary else {}
	var sd = ud.get("stats", {})
	var st: Dictionary = sd if sd is Dictionary else {}
	st[key] = val
	ud["stats"] = st
	d.meta["unlocks"] = ud


func _reg_except(reg: Array[String], excl: String) -> Array:
	var out: Array = []
	for p in reg:
		if p != excl:
			out.append(p)
	return out


func _find_regular_by_stem(reg: Array[String], stem: String) -> String:
	for p in reg:
		if p.get_file().get_basename() == stem:
			return p
	return reg[0] if not reg.is_empty() else ""


func _touch_run_save() -> void:
	var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string("{}")
		f.close()


func _meta_labels_clean(d: DuelController) -> bool:
	var rx := RegEx.new()
	rx.compile("\\d+\\s*/\\s*12")
	var stack: Array = [d.hud.meta_screen]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Label:
			var t := String((n as Label).text)
			if t.contains("隐藏") or t.contains("封印") or t.contains("首领") or rx.search(t) != null:
				return false
		for c in n.get_children():
			stack.append(c)
	return true


# ---------------- 1 + 5：12+1 集合与老档兼容 ----------------

func test_set_and_legacy_compat() -> void:
	var d := await _make_duel()
	var reg := d.regular_boss_paths()
	var c_act := {1: 0, 2: 0, 3: 0}
	var sorted_ok := true
	var prev_act := 0
	var prev_p := ""
	for p in reg:
		var r: RoomData = load(p)
		if r == null or r.final_boss or String(r.kind) != "boss":
			sorted_ok = false
			continue
		var a := int(r.act)
		c_act[a] = int(c_act.get(a, 0)) + 1
		if a < prev_act or (a == prev_act and p < prev_p):
			sorted_ok = false
		prev_act = a
		prev_p = p
	_check(reg.size() == 12 and int(c_act[1]) == 4 and int(c_act[2]) == 5 and int(c_act[3]) == 3 and not reg.has(HERO) and sorted_ok,
		"regular_boss_paths() 精确 12 条（ACT1=4/ACT2=5/ACT3=3）按 (act,path) 排序且不含终局")
	var finals: Array = []
	for r in d.ALL_ROOMS:
		if r != null and bool(r.final_boss):
			finals.append(String(r.resource_path))
	_check(finals == [HERO], "hero_shadow.tres 是全部房间中唯一 final_boss=true")

	# 仅 career.bosses 12 条老档即可解锁
	_set_defeated_regular(d, reg)
	_set_unlock_boss_ids(d, [])
	_check(d.defeated_regular_boss_set().size() == 12 and d.is_final_boss_unlocked() and d.should_enter_final_boss(),
		"老档兼容：仅 career.bosses 12 条（无 unlocks.boss_ids）即判定 12/12 已解锁")

	# 11 常规 + hero_shadow + name:* 临时项 → 仍未解锁
	var eleven := _reg_except(reg, reg[11])
	_set_defeated_regular(d, eleven)
	_set_unlock_boss_ids(d, [HERO, "name:临时假首领"])
	d._career._bosses.append(HERO)
	d._career._write()
	_check(not d.is_final_boss_unlocked() and d.defeated_regular_boss_set().size() == 11,
		"11 常规 + hero_shadow + name:* 条目 → 常规集合仍只计 11、未解锁终局")

	# 终局击败多种统计口径点亮
	_set_defeated_regular(d, eleven)
	_set_stat(d, "final_peaceful", 0)
	_check(not d.is_final_boss_defeated(), "无终局击败记录时 is_final_boss_defeated() == false")
	_set_stat(d, "final_peaceful", 2)
	_check(d.is_final_boss_defeated(), "unlocks.stats.final_peaceful > 0 → is_final_boss_defeated() == true")
	_set_stat(d, "final_peaceful", 0)
	_set_stat(d, "final_kills", 1)
	_check(d.is_final_boss_defeated(), "unlocks.stats.final_kills > 0 → is_final_boss_defeated() == true")
	_set_stat(d, "final_kills", 0)
	_set_defeated_regular(d, reg)
	d._career._bosses.append(HERO)
	d._career._write()
	_check(d.is_final_boss_defeated(), "career.bosses 记录 hero_shadow 路径 → 终局已击败点亮")

	# BALANCE / demo 门控关闭时 should_enter_final_boss 为 false

	var orig_demo: bool = bool(d.demo_config.enabled)
	d.demo_config.enabled = true
	d.demo_config.act_only = true
	_check(d.demo_active() and not d.should_enter_final_boss(), "Demo act_only 模式下即使 12/12 也不进入隐藏终局")
	d.demo_config.enabled = orig_demo
	d.demo_config.act_only = false

	await _free_duel(d)


# ---------------- 4：未击败首领优先抽取 ----------------

func test_pick_boss_unbeaten_priority() -> void:
	var d := await _make_duel()
	var reg := d.regular_boss_paths()
	var cands: Array = []
	var paths2: Array[String] = []
	for p in reg:
		var r: RoomData = load(p)
		if int(r.act) == 2:
			cands.append(r)
			paths2.append(p)
	var unbeaten_p: String = paths2[4]
	_set_defeated_regular(d, paths2.slice(0, 4))
	var hit_target := 0
	for i in range(30):
		var rng := RandomNumberGenerator.new()
		rng.seed = 3100 + i
		var b: RoomData = d.run_setup.pick_boss(cands, rng)
		if b != null and String(b.resource_path) == unbeaten_p:
			hit_target += 1
	_check(hit_target == 30, "ACT2 4/5 击败：跨 30 个局部种子 pick_boss 100%% 抽出唯一未击败首领（%d/30）" % hit_target)

	_set_defeated_regular(d, paths2)
	var picked_set := {}
	var in_cands_ok := true
	for i in range(30):
		var rng2 := RandomNumberGenerator.new()
		rng2.seed = 4100 + i
		var b2: RoomData = d.run_setup.pick_boss(cands, rng2)
		if b2 == null or not paths2.has(String(b2.resource_path)):
			in_cands_ok = false
		else:
			picked_set[String(b2.resource_path)] = true
	_check(in_cands_ok and picked_set.size() >= 2,
		"ACT2 5/5 全击败后恢复多首领加权随机（30 种子命中 %d 种不同首领）" % picked_set.size())
	await _free_duel(d)


# ---------------- 2 + 3：节点模式流转 ----------------

func _node_unbeaten_flow_case(d: DuelController, boss_path: String, label: String) -> void:
	d.run_nodes = RunNodesScript.new(d)
	d.run_nodes.act = 3
	var rb: RoomData = load(boss_path)
	d.ROOMS.assign([rb])
	d.room_index = 0
	d.current_room = rb
	d.current_act = 3
	d.in_interroom = false
	d.hud.meta_screen.visible = false
	_check(d._is_run_final(0) and not d.has_next_battle(), label + "：节点模式未解锁时 ACT3 常规首领 _is_run_final=true 且 has_next_battle=false")

	# 路径 1：战利品结算 _after_victory 直接普通结局
	_touch_run_save()
	d.room_flow._after_victory()
	_check(d.hud.meta_screen.visible and not FileAccess.file_exists(RUN_SAVE.SAVE_PATH) and not FileAccess.file_exists(RUN_SAVE.SAVE_TMP_PATH)
		and not d.ROOMS.has(load(HERO)) and _meta_labels_clean(d),
		label + "：_after_victory 清局内存档并展示纯净普通结局（无隐藏/封印/X12/首领字样）")

	# 路径 2：节点推进 _node_begin_next_act 分支同样普通结局
	d.hud.meta_screen.visible = false
	_touch_run_save()
	d._node_begin_next_act()
	_check(d.hud.meta_screen.visible and not FileAccess.file_exists(RUN_SAVE.SAVE_PATH)
		and String(d.ROOMS.back().resource_path) != HERO and _meta_labels_clean(d),
		label + "：_node_begin_next_act 清局内存档并展示纯净普通结局、不追加终局房")


func test_node_flow_normal_ending_and_12th_unlock() -> void:
	# 0/12
	var d0 := await _make_duel()
	_set_defeated_regular(d0, [])
	var act3_boss := _find_regular_by_stem(d0.regular_boss_paths(), "shattered_king")
	_node_unbeaten_flow_case(d0, act3_boss, "节点 0/12")
	await _free_duel(d0)

	# 11/12 未解锁 + 当场补齐第 12 位（在同一实例先验证 11/12 普通结局，再模拟击倒第 12 位并推进）
	var d := await _make_duel()
	var reg := d.regular_boss_paths()
	var target := _find_regular_by_stem(reg, "grand_inquisitor")
	_set_defeated_regular(d, _reg_except(reg, target))
	_check(not d.is_final_boss_unlocked() and d.defeated_regular_boss_set().size() == 11, "节点 11/12：is_final_boss_unlocked=false")
	_node_unbeaten_flow_case(d, target, "节点 11/12")

	# 本局击倒最后第 12 位（战斗落账发生在战利品推进之前）
	d.hud.meta_screen.visible = false
	d._career._bosses.append(target)
	d._career._write()
	_check(d.is_final_boss_unlocked() and d.should_enter_final_boss(), "节点：击倒第 12 位落账后 is_final_boss_unlocked 当场翻 true")
	d.run_nodes = RunNodesScript.new(d)
	d.run_nodes.act = 3
	var tb: RoomData = load(target)
	d.ROOMS.assign([tb])
	d.room_index = 0
	d.current_room = tb
	await _node_12th_enter(d, "节点：11/12 开局当场补齐第 12 位后推进")
	await _free_duel(d)


func _node_12th_enter(d: DuelController, label: String) -> void:
	d._node_begin_next_act()
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	_check(d.current_room != null and bool(d.current_room.final_boss) and String(d.current_room.resource_path) == HERO
		and String(d.ROOMS.back().resource_path) == HERO and not d.hud.meta_screen.visible,
		label + "：无解锁弹窗直接追加并切入 hero_shadow 终局之战")


# ---------------- 2 + 3：线性模式流转 ----------------

func test_linear_flow_normal_ending_and_12th_unlock() -> void:
	# 已 12/12 开局：build_run 预带终局首领
	var d_pre := await _make_duel()
	d_pre.run_nodes = null
	_set_defeated_regular(d_pre, d_pre.regular_boss_paths())
	var pre_run: Array[RoomData] = d_pre.run_setup.build_run()
	_check(pre_run.size() > 0 and String(pre_run.back().resource_path) == HERO and bool(pre_run.back().final_boss),
		"线性：开局已 12/12 时 build_run() 预追加 final_boss 至末尾")
	await _free_duel(d_pre)

	for label_cnt in ["线性 0/12", "线性 11/12"]:
		var d := await _make_duel()
		d.run_nodes = null
		var reg := d.regular_boss_paths()
		var last_reg := _find_regular_by_stem(reg, "abyss_watcher")
		_set_defeated_regular(d, [] if label_cnt.begins_with("线性 0") else _reg_except(reg, last_reg))
		var built: Array[RoomData] = d.run_setup.build_run()
		var has_final_in_built := false
		for r in built:
			if r != null and bool(r.final_boss):
				has_final_in_built = true
		d.ROOMS.assign(built)
		d.room_index = d.ROOMS.size() - 1
		d.current_room = d.ROOMS[d.room_index]
		d.current_act = int(d.current_room.act)
		d.in_interroom = false
		d._chapter_pending_next_idx = -1
		d.hud.meta_screen.visible = false
		_check(not has_final_in_built and not d.current_room.final_boss and int(d.current_room.act) == 3,
			label_cnt + "：开局未解锁时 build_run() 不追加 final_boss")
		_touch_run_save()
		d.room_flow._after_victory()
		_check(d.hud.meta_screen.visible and not FileAccess.file_exists(RUN_SAVE.SAVE_PATH)
			and String(d.ROOMS.back().resource_path) != HERO and _meta_labels_clean(d),
			label_cnt + "：打完 ACT3 首领走纯净普通结局、清局内存档、无剧透文案")

		# 同档补齐第 12 位 → 动态追加并进入 hero_shadow
		if label_cnt.begins_with("线性 11"):
			d.hud.meta_screen.visible = false
			_set_defeated_regular(d, reg)
			_check(d.should_enter_final_boss(), "线性：本局补满 12/12 后 should_enter_final_boss() 翻 true")
			var size_before: int = d.ROOMS.size()
			d.in_interroom = false
			d._chapter_pending_next_idx = -1
			d.room_flow._after_victory()
			_check(d.ROOMS.size() == size_before + 1 and String(d.ROOMS.back().resource_path) == HERO
				and not d.hud.meta_screen.visible and d.in_interroom,
				"线性当场补齐：_after_victory 动态追加终局首领至 ROOMS 末尾且进入歇期、不走普通结局")
			d.room_flow.on_next_room_pressed()
			await get_tree().process_frame
			await get_tree().process_frame
			await get_tree().process_frame
			_check(d.current_room != null and String(d.current_room.resource_path) == HERO and bool(d.current_room.final_boss),
				"线性当场补齐：推进下一房真实切入 hero_shadow 终局战斗")
		await _free_duel(d)


# ---------------- 6：图鉴数据与面板隐私/宽度 ----------------

func test_codex_entries_and_privacy(d: DuelController) -> void:
	_set_defeated_regular(d, [])
	_set_stat(d, "final_peaceful", 0)
	_set_stat(d, "final_kills", 0)
	_set_stat(d, "final_clears", 0)
	# career.bosses 清掉 hero_shadow
	var cb: Array = []
	d._career._bosses.assign(cb)
	d._career._write()

	var entries: Array = d._codex.list_entries("boss")
	var order_ok := entries.size() == 13
	if order_ok:
		var reg := d.regular_boss_paths()
		for i in range(12):
			if String(entries[i]["path"]) != reg[i]:
				order_ok = false
		if String(entries[12]["path"]) != HERO or not bool(entries[12]["is_final"]):
			order_ok = false
	_check(order_ok and d._codex.total_count("boss") == 13 and d._codex.owned_count("boss") == 0,
		"CodexSystem.list_entries(\"boss\") 固定 13 条且顺序为 ACT1×4→ACT2×5→ACT3×3→终局末席")

	var privacy_ok := true
	for e in entries:
		var nm := String(e["name"])
		var dl: Array[String] = d._codex.detail_lines("boss", String(e["path"]))
		var dl1: Array[String] = d._codex.detail_lines(String(e["path"]))
		var joined := nm + "|" + "|".join(dl)
		if bool(e["owned"]) or nm != "？？？" or dl.size() != 1 or dl[0] != "？？？" or dl1 != dl:
			privacy_ok = false
		for bad in ["勇者", "阴影", "解锁", "12", "首领", "条件"]:
			if joined.contains(bad):
				privacy_ok = false
	_check(privacy_ok, "隐私红线：13 席全未击败时名称与详情仅为纯 ？？？，不含勇者/阴影/解锁/12/首领/条件等词")

	# 点亮第 1 位常规首领与终局（final_peaceful）后显示真实名称与详情
	var reg_paths := d.regular_boss_paths()
	_set_defeated_regular(d, [reg_paths[0]])
	_set_stat(d, "final_peaceful", 1)
	var e2: Array = d._codex.list_entries("boss")
	var r0: RoomData = load(reg_paths[0])
	var l0: String = "|".join(d._codex.detail_lines("boss", reg_paths[0]))
	var l12: String = "|".join(d._codex.detail_lines("boss", HERO))
	_check(bool(e2[0]["owned"]) and String(e2[0]["name"]) == String(r0.name) and l0.contains(String(r0.name)) and l0.contains("第 1 幕")
		and l0.contains("机制：") and l0.contains("毒腺囊"),
		"击败首位常规首领后点亮真实名称/幕次/元素/机制/信物详情")
	_check(bool(e2[12]["owned"]) and String(e2[12]["name"]) == "勇者的阴影" and l12.contains("勇者的阴影") and l12.contains("勇者之证")
		and d._codex.owned_count("boss") == 2,
		"终局和解/击败后第 13 席点亮「勇者的阴影」及信物「勇者之证」")


func test_codex_panel_layout(d: DuelController) -> void:
	_set_defeated_regular(d, [])
	_set_stat(d, "final_peaceful", 0)
	_set_stat(d, "final_kills", 0)
	_set_stat(d, "final_clears", 0)
	d._career._bosses.clear()
	d._career._write()

	var host := Control.new()
	host.custom_minimum_size = Vector2(480, 270)
	host.size = Vector2(480, 270)
	add_child(host)
	var cp = CodexPanelScript.new()
	host.add_child(cp)
	cp.size = Vector2(480, 270)
	cp.configure(d, null)
	cp.open()
	cp._set_kind("boss")
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame

	var tabs := _find_tabs_row(cp)
	var tab_texts: Array[String] = []
	var min_sum := 0.0
	var right_edge_rel := -1.0
	if tabs != null:
		for b in tabs.get_children():
			if b is Button:
				tab_texts.append(String((b as Button).text))
				min_sum += (b as Button).get_combined_minimum_size().x
		if tab_texts.size() == 5:
			min_sum += tabs.get_theme_constant("separation") * (tab_texts.size() - 1)
			var last_b: Button = null
			for b2 in tabs.get_children():
				if b2 is Button:
					last_b = b2
			right_edge_rel = (last_b.global_position.x + last_b.size.x) - cp.global_position.x
	_check(tabs != null and tab_texts == ["武器", "技能", "护符", "消耗品", "首领"]
		and min_sum <= 464.0 and right_edge_rel > 0.0 and right_edge_rel <= 480.0,
		"480×270 视口 5 页签顺序正确且横向不溢出（min总宽=%.1f ≤ 464，末钮右缘=%.1f ≤ 480）" % [min_sum, right_edge_rel])

	var head_ok := false
	var row_texts: Array[String] = []
	var tip_clean := true
	var unowned_disabled := true
	for c in cp._list.get_children():
		if c is Label and (c as Label).text.begins_with("已记录"):
			head_ok = String((c as Label).text) == "已记录 0 / 13"
		elif c is Button:
			var rb := c as Button
			row_texts.append(String(rb.text))
			if String(rb.tooltip_text) != "" or rb.tooltip_text.contains("使用"):
				tip_clean = false
			if rb.disabled != true:
				unowned_disabled = false
	var rows_ok := row_texts.size() == 13
	for t in row_texts:
		if t != "· ？？？":
			rows_ok = false
	_check(head_ok and rows_ok and tip_clean and unowned_disabled,
		"首领页签顶部显示「已记录 0 / 13」（非 12+1），13 行均为「· ？？？」且禁用、tooltip 为空（无「使用 0 次」）")

	host.remove_child(cp)
	cp.queue_free()
	host.queue_free()
	await get_tree().process_frame


func _find_tabs_row(root: Node) -> HBoxContainer:
	for c in root.get_children():
		if c is HBoxContainer:
			var texts: Array[String] = []
			for b in c.get_children():
				if b is Button:
					texts.append(String((b as Button).text))
			if texts == ["武器", "技能", "护符", "消耗品", "首领"]:
				return c
		var found := _find_tabs_row(c)
		if found != null:
			return found
	return null


# ---------------- 7：零全局 RNG ----------------

func test_zero_global_rng(d: DuelController) -> void:
	var reg := d.regular_boss_paths()
	_set_defeated_regular(d, reg.slice(0, 4))
	var cands: Array = []
	for p in reg:
		cands.append(load(p))
	seed(918273)
	var expected: Array = [randi(), randi(), randi(), randi()]
	seed(918273)
	for i in range(10):
		d.is_final_boss_unlocked()
		d.defeated_regular_boss_set()
		d.regular_boss_paths()
		d.is_final_boss_defeated()
		d.should_enter_final_boss()
		var rng := RandomNumberGenerator.new()
		rng.seed = 9000 + i
		d.run_setup.pick_boss(cands, rng)
		d._codex.list_entries("boss")
		d._codex.detail_lines("boss", HERO)
		d._codex.detail_lines("boss", reg[i % reg.size()])
	var got: Array = [randi(), randi(), randi(), randi()]
	_check(got == expected, "is_final_boss_unlocked / pick_boss(局部RNG) / 首领图鉴查询全程零全局 randi 消耗")
