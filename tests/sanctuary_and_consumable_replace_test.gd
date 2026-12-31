extends Node

# Sprint 7A 契约测试：幕间圣所（ACT1 去阻塞 + Boss 预告 + 锻魂三选一 + 幕间行商与冻结/存档）
# 与消耗品满 4 格替换三入口闭环。node / legacy 双口径均可运行。

const RUN_SAVE_UTIL = preload("res://scripts/systems/run_save.gd")
const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SHORT := "res://resources/weapon_templates/short_sword.tres"

var _checks := 0
var _fails := 0
var _d: DuelController
var _vp_rect := Rect2(Vector2.ZERO, Vector2(480, 270))


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	await _boot()
	await _test_act1_open_and_overview()
	await _test_sanctuary_boss_layout_and_shop_entry()
	await _test_three_boons_and_tuning_discount()
	await _test_sanctuary_shop_freeze_buy_sell_and_save_load()
	await _test_consumable_replace_chest_shop_loot_and_rng()
	_d.queue_free()
	await get_tree().process_frame
	print("S7A|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("S7A|PASS|" + msg)
	else:
		_fails += 1
		print("S7A|FAIL|" + msg)


func _boot() -> void:
	SaveSystem.reset_lobby_data()
	RUN_SAVE_UTIL.clear_save()
	seed(20261231)
	_d = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_d)
	for i in 3:
		await get_tree().process_frame
	_d.demo_config.enabled = false
	_d.presentation_skip = true
	_d.selected_loadout.assign([IRON, SHORT])
	_d.selected_skills.clear()
	_d.selected_charms.clear()
	_d.run_weapon_inventory.assign([IRON, SHORT])
	_d._confirm_loadout()
	_d.hud.relic_ceremony_enabled = false
	if _d.reel_system != null and _d.reel_system.get("_timer") != null:
		_d.reel_system._timer.stop()
	_d.hud.meta_screen.visible = false
	_d.hud._ensure_replace_dialog()


func _first_idx_of_act(act: int) -> int:
	for i in range(_d.ROOMS.size()):
		if int((_d.ROOMS[i] as RoomData).act) == act:
			return i
	return -1


# 走真实跨幕入口进入第 act（2/3）幕圣所
func _enter_sanctuary_flow(act: int) -> void:
	var ci = _d._chapter_intro
	ci.hide()
	ci._shown_acts.erase(act)
	_d._chapter_shown_acts.erase(act)
	_d._chapter_pending_next_idx = -1
	_d.hud.hide_shop_screen()
	if _d.run_nodes != null:
		_d.run_nodes.begin_act(act - 1)
		_d.current_act = act - 1
		_d._node_begin_next_act()
	else:
		var fi := _first_idx_of_act(act)
		_d.room_index = maxi(0, fi - 1)
		_d.current_act = act - 1
		_d.in_interroom = true
		_d.room_flow.post_battle_active = false
		_d._on_next_room_pressed()
	for i in 2:
		await get_tree().process_frame


func _fresh_boon_sanctuary(act: int) -> void:
	_d.growth.reset_run()
	_d._boon_banner_acts.clear()
	_d.hud.act_boon_banner_count = 0
	await _enter_sanctuary_flow(act)


func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = code
	return ev


func _all_buttons(root: Node) -> Array:
	var out: Array = []
	if root == null:
		return out
	for c in root.get_children():
		if c is Button:
			out.append(c)
		out.append_array(_all_buttons(c))
	return out


func _btn_exact(root: Node, txt: String) -> Button:
	for b in _all_buttons(root):
		if String((b as Button).text) == txt:
			return b
	return null


func _btn_contains(root: Node, sub: String) -> Button:
	for b in _all_buttons(root):
		if String((b as Button).text).contains(sub):
			return b
	return null


func _replace_btn_for_uid(uid: String) -> Button:
	for b in _all_buttons(_d.hud._replace_vbox):
		var btn := b as Button
		for info in btn.pressed.get_connections():
			var c: Callable = info["callable"]
			if c.get_bound_arguments().has(uid):
				return btn
	return null


func _boss_info_text() -> String:
	var out := ""
	var ci = _d._chapter_intro
	for c in ci.boss_info.get_children():
		if c is Label:
			out += String(c.text) + "\n"
	return out


func _shelf_sig() -> String:
	var parts: Array[String] = []
	for o in _d._shop_system.shop_offers:
		parts.append("%s:%s:%d:%s" % [String(o.get("kind", "")), String(o.get("path", "")), int(o.get("price", 0)), str(bool(o.get("sold", false)))])
	return "|".join(parts)


func _active_paths() -> Array[String]:
	var out: Array[String] = []
	for fn in DirAccess.get_files_at("res://resources/consumables"):
		var f := String(fn)
		if not f.ends_with(".tres"):
			continue
		var p := "res://resources/consumables/" + f
		var cd = load(p)
		if cd != null and String(cd.get("category")) == "active":
			out.append(p)
	out.sort()
	return out


func _test_act1_open_and_overview() -> void:
	_check(not _d._chapter_intro.visible and _d._chapter_pending_next_idx == -1, "ACT1 开局无阻塞 ChapterIntro 弹窗、无 pending")
	var in_first: bool = (int(_d.room_index) == 0 and not _d.in_interroom) if _d.run_nodes == null else (_d.in_interroom and _d.run_nodes != null)
	_check(not _d.in_loadout and in_first, "ACT1 开局直接进首房战斗/节点 1 岔路待机、不卡开局弹窗")
	var d1: Dictionary = _d.chapter_intro_data(1)
	_check(String(d1.get("boss_name", "")) != "" and d1.has("weakness") and d1.has("boss_element_label"),
		"chapter_intro_data(1) 完整保留 ACT1 Boss 名称/元素/弱点（%s）" % String(d1.get("boss_name", "")))
	var ov: Dictionary = _d.run_overview()
	_check(String(ov.get("act_boss_name", "")) == String(d1.get("boss_name", "")) and String(ov.get("act_boss_weak", "")) != "",
		"run_overview() 含本幕首领名与弱点")
	var menu = _d.hud.esc_menu
	menu.open()
	menu.show_page("overview")
	var txt := "\n".join(menu.rendered_texts)
	menu.close()
	_check(txt.contains("本幕首领：%s（%s · 弱 " % [String(d1.get("boss_name", "")), String(d1.get("boss_element_label", ""))]),
		"EscMenu 本局概览展示「本幕首领：名称（元素 · 弱 弱点）」行")


func _test_sanctuary_boss_layout_and_shop_entry() -> void:
	await _enter_sanctuary_flow(2)
	var ci = _d._chapter_intro
	_check(ci.visible, "ACT2 跨幕进入幕间圣所（_chapter_intro.visible=true）")
	var d2: Dictionary = _d.chapter_intro_data(2)
	var btxt := _boss_info_text()
	var wk: Array = d2.get("weakness", [])
	var wk0: String = String(wk[0]) if wk.size() > 0 else ""
	_check(btxt.contains(String(d2.get("boss_name", ""))) and btxt.contains(String(d2.get("boss_element_label", ""))) and (wk0 == "" or btxt.contains(wk0)),
		"圣所 boss_info 展示下幕真实 Boss 名/元素/弱点（%s）" % String(d2.get("boss_name", "")))
	_check(ci.power_btn.visible and ci.hp_btn.visible and ci.tuning_btn.visible, "三枚锻魂按钮（淬锋/磐岩/调律）均可见")
	var vp := ci.get_global_rect()
	_check(ci.continue_btn != null and ci.power_btn.get_global_rect().intersects(vp), "圣所根控件覆盖视口（size=%s）" % str(ci.size))
	for b in [ci.power_btn, ci.hp_btn, ci.tuning_btn, ci.continue_btn, ci.shop_btn]:
		var r: Rect2 = (b as Button).get_global_rect()
		_check(_vp_rect.encloses(r), "按钮 %s 完整位于 480×270 内（rect=%s）" % [(b as Button).text, str(r)])
	_check(ci.continue_btn.disabled, "未选锻魂前 continue_btn.disabled == true")
	ci._unhandled_input(_key(KEY_SPACE))
	ci._unhandled_input(_key(KEY_ENTER))
	ci._unhandled_input(_key(KEY_ESCAPE))
	_check(ci.visible and _d.hud.esc_menu != null and not _d.hud.esc_menu.visible and not get_tree().paused,
		"未选锻魂按空格/回车/ESC 均不跳过、不关屏、不开 EscMenu")
	_check(String(ci.boon_hint.text).contains("请先选择"), "未选锻魂 ESC 提示「请先选择一项幕间锻魂」（实 %s）" % String(ci.boon_hint.text))

	# 幕间行商入口：z_index 高于圣所、开关货架不漂移、离店回圣所不推进
	var rm_before: int = int(_d.room_index)
	ci.shop_btn.pressed.emit()
	await get_tree().process_frame
	_check(_d.hud.shop_screen_is_open() and int(_d.hud.shop_screen.z_index) > int(ci.z_index),
		"圣所「幕间行商」按钮打开 ShopScreen 且 z_index 高于圣所（%d > %d）" % [int(_d.hud.shop_screen.z_index), int(ci.z_index)])
	var sig0 := _shelf_sig()
	var offer_cnt: int = _d._shop_system.shop_offers.size()
	var w_cnt := 0
	var kinds := {}
	for o in _d._shop_system.shop_offers:
		if String(o.get("kind", "")) == "weapon":
			w_cnt += 1
		kinds[String(o.get("kind", ""))] = true
	_check(offer_cnt >= 4 and offer_cnt <= 5 and w_cnt >= 1, "圣所货架 4~5 格且保底含武器（格数=%d 武器=%d 类别=%s）" % [offer_cnt, w_cnt, str(kinds.keys())])
	_d.hud.shop_screen.leave_btn.pressed.emit()
	await get_tree().process_frame
	_check(not _d.hud.shop_screen_is_open() and ci.visible and int(_d.room_index) == rm_before,
		"从圣所行商点离开：关店回到圣所且不推进房间/节点")
	ci.shop_btn.pressed.emit()
	await get_tree().process_frame
	_check(_shelf_sig() == sig0, "反复开关圣所行商货架完全冻结（同一冻结货架）")
	ci._unhandled_input(_key(KEY_ESCAPE))
	_check(not _d.hud.shop_screen_is_open() and ci.visible, "商店打开时按 ESC 关店回圣所")


func _test_three_boons_and_tuning_discount() -> void:
	var ci = _d._chapter_intro
	# power 淬锋
	await _fresh_boon_sanctuary(2)
	var p0: int = int(_d._reward_system.run_power_bonus)
	ci.power_btn.pressed.emit()
	_check(int(_d._reward_system.run_power_bonus) == p0 + 8, "淬锋：run_power_bonus +8")
	_check(ci.power_btn.disabled and ci.hp_btn.disabled and ci.tuning_btn.disabled and not ci.continue_btn.disabled,
		"选完后三卡全部锁死、选中高亮且「踏入下一幕」解锁")
	var p1: int = int(_d._reward_system.run_power_bonus)
	ci.choose_boon("hp")
	_check(int(_d._reward_system.run_power_bonus) == p1 and String(_d.growth.boon_choices.get(2, "")) == "power",
		"同幕幂等守卫：已选淬锋后改选调律/磐岩无效")

	# hp 磐岩：精确回复 +25（远离上限）与钳位
	await _fresh_boon_sanctuary(2)
	_d.player_hp_max = 100
	_d.player_hp = 50
	var mx0: int = int(_d.player_hp_max)
	ci.hp_btn.pressed.emit()
	_check(int(_d.player_hp_max) == mx0 + 15 and int(_d.player_hp) == 75,
		"磐岩：最大生命 +15 且精确回复 +25（50 → %d，上限 %d）" % [int(_d.player_hp), int(_d.player_hp_max)])

	await _fresh_boon_sanctuary(2)
	_d.player_hp_max = 100
	_d.player_hp = 90
	ci.hp_btn.pressed.emit()
	_check(int(_d.player_hp) == int(_d.player_hp_max) and int(_d.player_hp_max) == 115, "磐岩：接近满血时回复钳位至新上限（115）")

	# tuning 调律：重抽基础费 5→3、保底 3、递增 3/8/13，免费刷新 +1 当场可用
	await _fresh_boon_sanctuary(2)
	var free0: int = int(_d._shop_system.free_rerolls_per_room())
	var dc = _d._reward_system._draft_composer
	_check(dc.base_paid_reroll_cost() == 5, "未选锻魂时重抽基础费为 5 金")
	ci.tuning_btn.pressed.emit()
	_check(dc.base_paid_reroll_cost() == 3 and int(_d.growth.boon_reroll_discount()) == 2, "调律：重抽基础费 5→3（discount=2）")
	_check(int(_d._shop_system.free_rerolls_per_room()) == free0 + 1, "调律：free_rerolls_per_room 立即 +1（%d → %d）" % [free0, int(_d._shop_system.free_rerolls_per_room())])
	_check(String(_d.hud.esc_menu._boon_choice_line(_d.run_overview())).contains("调律"), "EscMenu 锻魂行展示调律计数与效果（%s）" % String(_d.hud.esc_menu._boon_choice_line(_d.run_overview())))
	ci.open_sanctuary_shop()
	await get_tree().process_frame
	_check(int(_d._shop_system.reroll_price()) == 0, "选完调律后旁边幕间商店刷新价当场显示 0 金免费刷新")
	var g_before: int = int(_d.gold)
	_d._shop_system.on_shop_reroll_pressed()
	_check(int(_d.gold) == g_before and int(_d._shop_system.reroll_used) == 1, "调律赠送的免费刷新当场可用且不扣金币")
	_d.hud.hide_shop_screen()
	dc.reset_reroll_state()
	var c0: int = int(dc.paid_reroll_cost)
	dc.note_paid_reroll()
	var c1: int = int(dc.paid_reroll_cost)
	_check(c0 == 3 and c1 == 8, "调律后重抽递增序列从 3 起（%d → %d，符合 3/8/13）" % [c0, c1])
	_d.growth.grant_act_boon(3, "tuning")
	_check(dc.base_paid_reroll_cost() == 3 and int(_d.growth.boon_reroll_discount()) == 4, "两幕叠加调律折扣递增但基础费仍保底 3 金")


func _test_sanctuary_shop_freeze_buy_sell_and_save_load() -> void:
	await _fresh_boon_sanctuary(2)
	var ci = _d._chapter_intro
	_check(RUN_SAVE_UTIL.save_block_reason(_d).contains("锻魂"), "圣所内未选锻魂时因锻魂未选而拦截保存（%s）" % RUN_SAVE_UTIL.save_block_reason(_d))

	# 先自由购买 1 件消耗品再卖出（验证逛店买卖），随后选锻魂并保存
	var belt_n0: int = _d.consumable_slots.size()
	_d.gold = 500
	var buy_offer := {}
	for o in _d._shop_system.shop_offers:
		if String(o.get("kind", "")) == "active" and not bool(o.get("sold", false)) and belt_n0 < int(_d.CONSUMABLE_CAP):
			buy_offer = o
			break
	if not buy_offer.is_empty():
		_d._shop_system.on_shop_buy_pressed(buy_offer)
		_check(bool(buy_offer.get("sold", false)) and int(_d.consumable_slots.size()) == belt_n0 + 1, "圣所商店可正常购买货品（腰带 %d → %d）" % [belt_n0, int(_d.consumable_slots.size())])
		var new_uid := String(_d.consumable_slots.back().get("uid", ""))
		_d._shop_system.on_shop_sell_pressed(new_uid, "active")
		_check(int(_d.consumable_slots.size()) == belt_n0, "圣所商店可正常出售腰带货品并释放格位")

	ci.tuning_btn.pressed.emit()
	_check(RUN_SAVE_UTIL.save_block_reason(_d) == "", "选定调律后圣所允许「保存并退出」存档")
	var shelf_before := _shelf_sig()
	var gold_before: int = int(_d.gold)
	var belt_paths_before := _belt_paths()
	var choices_before := str(_d.growth.boon_choices)
	_check(RUN_SAVE_UTIL.save_run(_d), "圣所选完锻魂后 RUN_SAVE.save_run 写入成功")
	# 破坏内存现场：重抽货架并修改金币，验证读档原样恢复而非重掷
	_d._shop_system.on_shop_reroll_pressed()
	_d.gold = int(_d.gold) + 37
	var mutated_shelf := _shelf_sig()
	var ok_load := RUN_SAVE_UTIL.load_run(_d)
	for i in 3:
		await get_tree().process_frame
	_check(ok_load and bool(_d._chapter_intro.visible), "读档后成功恢复并重新打开幕间圣所现场")
	_check(_shelf_sig() == shelf_before and mutated_shelf != shelf_before, "读档货架与保存时逐件一致、绝不重掷货架")
	_check(int(_d.gold) == gold_before and _belt_paths() == belt_paths_before, "读档恢复金币与腰带状态（金币=%d）" % int(_d.gold))
	_check(str(_d.growth.boon_choices) == choices_before and int(_d.growth.boon_reroll_discount()) == 2
		and int(_d._reward_system._draft_composer.paid_reroll_base_discount) == 2,
		"读档精确恢复 boon_choices 与调律折扣（tuning 折扣=%d）" % int(_d.growth.boon_reroll_discount()))
	_check(RUN_SAVE_UTIL.save_block_reason(_d) == "", "读档恢复圣所后存档权限状态正常")
	RUN_SAVE_UTIL.clear_save()


func _d_safe_noop() -> void:
	pass


func _belt_paths() -> Array[String]:
	var out: Array[String] = []
	for s in _d.consumable_slots:
		out.append(String(s.get("path", "")))
	return out


func _fill_full_belt() -> Array[String]:
	var paths := _active_paths()
	var uids: Array[String] = []
	if paths.is_empty():
		return uids
	_d.consumable_slots.clear()
	_d._consumable_uid = maxi(int(_d._consumable_uid), 5000)
	for i in 4:
		var p: String = paths[i % paths.size()]
		var cd: ItemData = load(p)
		var uid := "c9%04d" % (100 + i)
		_d.consumable_slots.append({"path": p, "item_id": cd.item_id, "charges": cd.charges, "uid": uid})
		uids.append(uid)
	_d._refresh_consumable_panel()
	return uids


func _pick_new_active(exclude_paths: Array) -> String:
	for p in _active_paths():
		if not exclude_paths.has(p):
			return p
	return _active_paths()[0]


func _test_consumable_replace_chest_shop_loot_and_rng() -> void:
	_check(_active_paths().size() >= 2, "前置：存在至少 2 种可选消耗品资源（%d 种）" % _active_paths().size())
	var ci = _d._chapter_intro
	if ci.visible:
		ci.hide()
	_d.hud.hide_shop_screen()
	_d.hud._replace_dialog.visible = false
	_d._chapter_pending_next_idx = -1

	# —— 1. 宝箱满腰带双按钮：替换取消回揭晓不吞宝箱 → 原位替换；次按钮折金币；无参兜底 ——
	var paths := _active_paths()
	var belt_old_uids := _fill_full_belt()
	_enter_chest_fixture("active", paths[paths.size() - 1])
	var prim := _btn_exact(_d.hud._special_dialog, "替换腰带道具")
	var sec := _btn_contains(_d.hud._special_dialog, "折算金币")
	_check(prim != null and sec != null, "宝箱开出消耗品且满 4/4 时揭晓层含「替换腰带道具」与「折算金币」双按钮")
	var snap_before := str(_belt_paths())
	if prim != null:
		prim.pressed.emit()
	await get_tree().process_frame
	_check(_d.hud._replace_dialog.visible, "点「替换腰带道具」弹出 request_consumable_replace 弹层")
	var cancel_b := _btn_exact(_d.hud._replace_vbox, "取消")
	if cancel_b != null:
		cancel_b.pressed.emit()
	await get_tree().process_frame
	_check(not _d.hud._replace_dialog.visible and not bool(_d._linear_special_done) and str(_belt_paths()) == snap_before,
		"替换弹层点取消：回到揭晓且不吞宝箱（_linear_special_done=false）、腰带不变")
	prim = _btn_exact(_d.hud._special_dialog, "替换腰带道具")
	if prim != null:
		prim.pressed.emit()
	await get_tree().process_frame
	var new_p1 := String((_d.ROOMS[_d._linear_special_idx] as RoomData).gimmick_params.get("item_path", ""))
	var rbtn: Button = _replace_btn_for_uid(String(belt_old_uids[1])) if belt_old_uids.size() > 1 else null
	if rbtn != null:
		rbtn.pressed.emit()
	await get_tree().process_frame
	_check(_d.consumable_slots.size() == 4 and String(_d.consumable_slots[1].get("path", "")) != "" and String(_d.consumable_slots[1].get("path", "")) == new_p1,
		"宝箱选旧腰带格确认后：该格原位替换为新消耗品、腰带仍 4 格（slot1=%s）" % String(_d.consumable_slots[1].get("path", "")))
	_check(rbtn != null, "宝箱替换弹层包含绑定旧腰带 uid 的候选按钮")

	# 次按钮折金币 + 无参 _linear_chest_open 原折现兜底
	_enter_chest_fixture("active", new_p1)
	var g0: int = int(_d.gold)
	sec = _btn_contains(_d.hud._special_dialog, "折算金币")
	if sec != null:
		sec.pressed.emit()
	await get_tree().process_frame
	_check(int(_d.gold) > g0 and _d.consumable_slots.size() == 4, "宝箱次按钮「折算金币」正常加金币且不塞腰带（+%d）" % (int(_d.gold) - g0))
	_enter_chest_fixture("active", new_p1)
	g0 = int(_d.gold)
	_d._linear_chest_open()
	_check(int(_d.gold) > g0 and _d.consumable_slots.size() == 4, "满腰带无参 _linear_chest_open() 保持原折现兜底语义")

	# —— 2. 商店满腰带：金币不足不弹窗；金币足弹窗原位替换扣金标 sold ——
	belt_old_uids = _fill_full_belt()
	_d.hud._replace_dialog.visible = false
	_d.gold = 5
	var poor_offer := {"kind": "active", "path": new_p1, "name": "测试新药水", "price": 25, "sold": false}
	_d.hud.shop_screen._on_shop_card_pressed(poor_offer)
	await get_tree().process_frame
	_check(not _d.hud._replace_dialog.visible and int(_d.gold) == 5 and not bool(poor_offer["sold"]),
		"商店满腰带金币不足：直接日志拦截、不弹替换窗、不扣款")
	_d.gold = 100
	var good_offer := {"kind": "active", "path": new_p1, "name": "测试新药水", "price": 25, "sold": false}
	_d.hud.shop_screen._on_shop_card_pressed(good_offer)
	await get_tree().process_frame
	_check(_d.hud._replace_dialog.visible, "商店满腰带金币足够：弹出消耗品替换窗（按钮文案带剩余次数）")
	var ui_uid := String(belt_old_uids[2])
	var b2 := _replace_btn_for_uid(ui_uid)
	var btn_txt_ok := false
	for b in _all_buttons(_d.hud._replace_vbox):
		if String((b as Button).text).contains("替换「") and String((b as Button).text).contains("剩"):
			btn_txt_ok = true
	_check(b2 != null and btn_txt_ok, "替换弹层按钮格式为「替换「名称」(剩N次)」且绑定对应 uid")
	if b2 != null:
		b2.pressed.emit()
	await get_tree().process_frame
	_check(int(_d.gold) == 75 and bool(good_offer["sold"]) and _d.consumable_slots.size() == 4
		and String(_d.consumable_slots[2].get("path", "")) == new_p1 and not _d.hud._replace_dialog.visible,
		"商店替换购买成功：扣 25 金、offer.sold=true、目标 uid 原位替换（实 slot2=%s）" % String(_d.consumable_slots[2].get("path", "")))

	# —— 3. 战利品三选一满腰带：UI 点击走替换（取消留屏），无参 settle_loot_offer 逻辑未改 ——
	belt_old_uids = _fill_full_belt()
	var loot_p := _pick_new_active(_belt_paths())
	var rs = _d._reward_system
	var was_draft: bool = bool(rs._draft_active)
	var old_view: Dictionary = rs._loot_view.duplicate(true)
	rs._draft_active = true
	rs._loot_settled = false
	rs._loot_view = {"options": [{"kind": "item", "category": "active", "grant": "gold", "path": loot_p, "title": "消耗品"}], "locked_index": -1}
	_d.room_flow.post_battle_active = false
	_d._on_loot_offer_chosen(0)
	await get_tree().process_frame
	_check(_d.hud._replace_dialog.visible and not bool(rs._loot_settled), "战利品满腰带点消耗品卡：弹替换窗且尚未结算")
	cancel_b = _btn_exact(_d.hud._replace_vbox, "取消")
	if cancel_b != null:
		cancel_b.pressed.emit()
	await get_tree().process_frame
	_check(not _d.hud._replace_dialog.visible and not bool(rs._loot_settled), "战利品替换点取消：留在本屏不结算、腰带不变")
	_d._on_loot_offer_chosen(0)
	await get_tree().process_frame
	var b3 := _replace_btn_for_uid(String(belt_old_uids[3]))
	if b3 != null:
		b3.pressed.emit()
	await get_tree().process_frame
	_check(bool(rs._loot_settled) and _d.consumable_slots.size() == 4 and String(_d.consumable_slots[3].get("path", "")) == loot_p,
		"战利品替换确认：原位替换腰带格并完成单次结算（slot3=%s）" % String(_d.consumable_slots[3].get("path", "")))
	rs._draft_active = was_draft
	rs._loot_view = old_view
	rs._loot_settled = false

	# —— 4. 圣所货架生成/锻魂选择/替换弹层构建 全局 randi() 零消耗 ——
	seed(778899)
	var seq_a := [randi(), randi(), randi(), randi(), randi()]
	seed(778899)
	_d._shop_system.roll_sanctuary_shop(2)
	_d.hud.request_consumable_replace("零 RNG 测试", "说明", _d._consumable_replace_cands(), Callable(), Callable())
	_d.hud._replace_dialog.visible = false
	var seq_b := [randi(), randi(), randi(), randi(), randi()]
	_check(seq_a == seq_b, "幕间行商货架生成与替换弹层构建全程全局 randi() 序列零消耗")


func _enter_chest_fixture(cat: String, item_path: String) -> void:
	_d.consumable_slots = _d.consumable_slots.duplicate(true)
	if _d.reel_system != null and _d.reel_system.get("_timer") != null:
		_d.reel_system._timer.stop()
	var r1 := RoomData.new()
	r1.name = "前哨房"
	r1.kind = "normal"
	r1.act = 1
	var rc := RoomData.new()
	rc.name = "契约测试宝箱"
	rc.kind = "chest"
	rc.act = 1
	rc.gimmick_params = {"special_kind": "chest", "category": cat, "item_path": item_path, "fallback_gold": 15}
	var r3 := r1
	_d.ROOMS.assign([r1, rc, r3])
	_d.run_nodes = null
	_d.node_mode_override = false
	_d.in_loadout = false
	_d._chapter_intro.hide()
	_d._start_linear_special(1)
	_d._linear_chest_reveal()
	if _d.reel_system != null and _d.reel_system.get("_timer") != null:
		_d.reel_system._timer.stop()
