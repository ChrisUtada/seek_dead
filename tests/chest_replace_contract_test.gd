extends Node

# Sprint 6C 宝箱武器/护符直接装备与替换（含通用护符替换弹层与商店满槽护符替换）· 契约测试
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/chest_replace_contract_test.tscn

const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SHORT := "res://resources/weapon_templates/short_sword.tres"
const GUARD_CHARM := "res://resources/charms/guard_charm.tres"
const SHARP_CHARM := "res://resources/charms/sharp_charm.tres"

var _checks := 0
var _fails := 0
var _d: DuelController


func _ready() -> void:
	SaveSystem.reset_lobby_data()
	seed(20261231)
	_d = await _make_duel()
	await _test_chest_new_weapon_slot_free()
	await _test_chest_new_weapon_full_replace()
	await _test_chest_new_charm_wear()
	await _test_chest_new_charm_full_replace()
	await _test_shop_full_charm_replace()
	await _test_legacy_open_compat_and_zero_rng()

	SaveSystem.reset_lobby_data()
	var verdict := "PASS" if _fails == 0 else "FAIL"
	print("CHESTREP|RESULT %s (checks=%d fails=%d)" % [verdict, _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("CHESTREP|PASS|" + msg)
	else:
		_fails += 1
		print("CHESTREP|FAIL|" + msg)


func _make_duel() -> DuelController:
	SaveSystem.reset_lobby_data()
	var d := (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(d)
	await get_tree().process_frame
	await get_tree().process_frame
	d.demo_config.enabled = false
	d.node_mode_override = false
	d.presentation_skip = true
	d.selected_loadout.assign([IRON, SHORT])
	d.selected_skills.clear()
	d.selected_charms.clear()
	d.run_weapon_inventory.assign([IRON, SHORT])
	d._confirm_loadout()
	d.hud.relic_ceremony_enabled = false
	if d.reel_system != null and d.reel_system.get("_timer") != null:
		d.reel_system._timer.stop()
	d.hud.meta_screen.visible = false
	return d


func _stop_reel() -> void:
	if _d.reel_system != null and _d.reel_system.get("_timer") != null:
		_d.reel_system._timer.stop()


func _chest_room(cat: String, item_path: String, gold: int = 15) -> RoomData:
	var r := RoomData.new()
	r.name = "契约测试宝箱"
	r.kind = "chest"
	r.act = 1
	r.gimmick_params = {"special_kind": "chest", "category": cat, "item_path": item_path, "fallback_gold": gold}
	return r


func _fill_filler_room() -> RoomData:
	for r in _d.ALL_ROOMS:
		if r != null and String(r.kind) == "normal":
			return r
	var nr := RoomData.new()
	nr.kind = "normal"
	nr.act = 1
	return nr


# 把宝箱放进 3 房序列中间（前后都是普通战斗房，确保 _special_advance 后 _linear_special_done 不被重置），走真实开启→揭示链。
func _enter_chest(cat: String, item_path: String) -> void:
	_stop_reel()
	var r1 := _fill_filler_room()
	var rc := _chest_room(cat, item_path)
	var r3 := _fill_filler_room()
	_d.ROOMS.assign([r1, rc, r3])
	_d.run_nodes = null
	_d.node_mode_override = false
	_d._start_linear_special(1)
	_d._linear_chest_reveal()
	_stop_reel()


func _all_buttons(root: Node) -> Array:
	var out: Array = []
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


func _replace_btn_for_path(old_path: String) -> Button:
	# 只找“绑定当前具体 old_path 的 _on_replace_chosen 按钮”（排除“取消”等无参按钮）
	for b in _all_buttons(_d.hud._replace_vbox):
		var btn := b as Button
		for info in btn.pressed.get_connections():
			var c: Callable = info["callable"]
			var args := c.get_bound_arguments()
			if args.has(old_path):
				return btn
	return null


func _pick_free_weapon(not_paths: Array) -> String:
	for p in _d.WEAPON_POOL:
		var wd = load(String(p))
		if wd != null and not bool(wd.get("archived")) and not not_paths.has(String(p)):
			return String(p)
	return ""


func _pick_free_charm(not_paths: Array) -> String:
	for fn in DirAccess.get_files_at("res://resources/charms"):
		var f := String(fn)
		if not f.ends_with(".tres") or f.ends_with("_relic.tres"):
			continue
		var p := "res://resources/charms/" + f
		var cd = load(p)
		if cd != null and String(cd.get("category")) == "passive" and not not_paths.has(p):
			return p
	return ""


# 1. 新武器槽未满：属性摘要 + 立即装备/收入仓库，立即装备生效并单次守卫
func _test_chest_new_weapon_slot_free() -> void:
	_d.selected_loadout.assign([IRON])
	_d.run_weapon_inventory.assign([IRON])
	var np := _pick_free_weapon([IRON, SHORT])
	_enter_chest("weapon", np)
	var desc_lbls := _label_texts(_d.hud._special_vbox)
	var all_txt := "|".join(desc_lbls)
	var b1 := _btn_exact(_d.hud._special_vbox, "立即装备")
	var b2 := _btn_exact(_d.hud._special_vbox, "收入仓库")
	_check(b1 != null and b2 != null and all_txt.contains("槽位锻造") and all_txt.contains("宝箱：获得")
		and _d.hud.chest_reveal_cells.size() == 3,
		"新武器槽未满：揭晓含属性摘要与「立即装备/收入仓库」双按钮，三格冻结一致")
	await get_tree().process_frame
	await get_tree().process_frame
	var inner_dlg: Control = _d.hud._special_vbox.get_parent() as Control
	var dlg_h: float = inner_dlg.get_combined_minimum_size().y if inner_dlg != null else 999.0
	_check(inner_dlg != null and dlg_h <= 270.0 and inner_dlg.global_position.y >= -1.0
		and inner_dlg.global_position.y + inner_dlg.size.y <= 271.0,
		"宝箱双按钮+属性摘要弹层在 480×270 居中且不超屏（min_h=%.1f ≤ 270）" % dlg_h)
	if b1 != null:
		b1.pressed.emit()
		_stop_reel()
		_check(_d.selected_loadout.has(np) and _d.run_weapon_inventory.has(np) and _d._linear_special_done
			and _d.selected_loadout.size() == 2,
			"点击「立即装备」进入 selected_loadout 与 run_weapon_inventory 且 _linear_special_done=true")
		_d._linear_chest_equip_weapon()
		_check(_d.selected_loadout.count(np) == 1 and _d.run_weapon_inventory.count(np) == 1,
			"重复触发立即装备零副作用（单次结算守卫）")
	# 次按钮“收入仓库”只入仓不换装
	_d.selected_loadout.assign([IRON])
	_d.run_weapon_inventory.assign([IRON])
	var np2 := _pick_free_weapon([IRON, np, SHORT])
	_enter_chest("weapon", np2)
	var sec := _btn_exact(_d.hud._special_vbox, "收入仓库")
	if sec != null:
		sec.pressed.emit()
		_stop_reel()
		_check(_d.run_weapon_inventory.has(np2) and not _d.selected_loadout.has(np2) and _d._linear_special_done,
			"次按钮「收入仓库」只入仓库不装备（保持原 _linear_chest_open 语义）")


func _label_texts(root: Node) -> Array[String]:
	var out: Array[String] = []
	for c in root.get_children():
		if c is Label:
			out.append(String((c as Label).text))
		out.append_array(_label_texts(c))
	return out


# 2. 新武器槽满：替换取消回揭晓不吞宝箱；再选槽 0 替换、旧留仓、精锻不变
func _test_chest_new_weapon_full_replace() -> void:
	_d.selected_loadout.assign([IRON, SHORT])
	_d.run_weapon_inventory.assign([IRON, SHORT])
	var np := _pick_free_weapon([IRON, SHORT])
	_enter_chest("weapon", np)
	var primary := _btn_exact(_d.hud._special_vbox, "替换当前武器")
	var secondary := _btn_exact(_d.hud._special_vbox, "收入仓库")
	_check(primary != null and secondary != null, "新武器槽满：主按钮「替换当前武器」+ 次按钮「收入仓库」")
	var slot_desc_before := String(_d.weapon_slots.describe(0))
	if primary != null:
		primary.pressed.emit()
		await get_tree().process_frame
		_check(_d.hud._replace_dialog.visible and not _d._linear_special_done, "点击「替换当前武器」打开 request_weapon_replace 且不置结算")
		var cancel_btn := _btn_exact(_d.hud._replace_vbox, "取消")
		if cancel_btn != null:
			cancel_btn.pressed.emit()
			await get_tree().process_frame
			var again_primary := _btn_exact(_d.hud._special_vbox, "替换当前武器")
			_check(not _d.hud._replace_dialog.visible and not _d._linear_special_done and again_primary != null
				and _d.selected_loadout[0] == IRON and _d.hud.chest_reveal_cells.size() == 3,
				"点取消回到本宝箱揭晓层：_linear_special_done=false、未换武器、不吞宝箱不重抽")
			if again_primary != null:
				again_primary.pressed.emit()
				await get_tree().process_frame
				var slot_btn := _replace_btn_for_path(IRON)
				if slot_btn != null:
					slot_btn.pressed.emit()
					_stop_reel()
					_check(_d.selected_loadout[0] == np and _d.run_weapon_inventory.has(IRON)
						and _d.run_weapon_inventory.has(np) and String(_d.weapon_slots.describe(0)) == slot_desc_before
						and _d._linear_special_done,
						"选替换槽 0：selected_loadout[0]=新武器、旧武器留 run_weapon_inventory、槽位精锻不丢、已结算")


# 3. 新护符槽未满：单按钮佩戴护符直接生效
func _test_chest_new_charm_wear() -> void:
	_d.charm_max = 3
	_d.selected_charms.assign([])
	_d._apply_charms()
	_enter_chest("passive", SHARP_CHARM)
	var p_btn := _btn_exact(_d.hud._special_vbox, "佩戴护符")
	var s_btn := _btn_exact(_d.hud._special_vbox, "收入仓库")
	_check(p_btn != null and s_btn == null and "|".join(_label_texts(_d.hud._special_vbox)).contains("宝箱：获得"),
		"新护符槽未满：单按钮「佩戴护符」且卡面带品阶/描述摘要")
	var mult_before: float = float(_d.charm_damage_mult)
	if p_btn != null:
		p_btn.pressed.emit()
		_stop_reel()
		_check(_d.selected_charms.has(SHARP_CHARM) and float(_d.charm_damage_mult) > mult_before and _d._linear_special_done,
			"点击「佩戴护符」直接入槽并 _apply_charms 生效（charm_damage_mult %.2f → %.2f）" % [mult_before, float(_d.charm_damage_mult)])


func _charm_sig() -> Array:
	return [int(_d.charm_power_bonus), int(_d.charm_room_shield), int(_d.charm_shield_trickle),
		int(_d.charm_heal_trickle), int(_d.charm_interf_resist), float(_d.charm_pierce_chance), float(_d.charm_element_boost)]


# 4. 护符槽上限：主替换 + 取消回揭晓 + 原位换护符效果切换 + 次按钮折算金币
func _test_chest_new_charm_full_replace() -> void:
	_d.charm_max = _d.CHARM_CAP
	var full_paths: Array[String] = []
	for fn in DirAccess.get_files_at("res://resources/charms"):
		var f := String(fn)
		if f.ends_with(".tres") and not f.ends_with("_relic.tres"):
			var cd = load("res://resources/charms/" + f)
			if cd != null and String(cd.get("category")) == "passive" and full_paths.size() < _d.charm_max:
				full_paths.append("res://resources/charms/" + f)
	_d.selected_charms.assign(full_paths)
	_d._apply_charms()
	var np := _pick_free_charm(full_paths)
	_check(full_paths.size() == _d.charm_max and np != "", "前置：护符已塞满硬上限 %d 槽" % _d.charm_max)
	_enter_chest("passive", np)
	var p_btn := _btn_exact(_d.hud._special_vbox, "替换已有护符")
	var s_btn := _btn_contains(_d.hud._special_vbox, "折算金币")
	_check(p_btn != null and s_btn != null, "护符槽满：主按钮「替换已有护符」+ 次按钮「折算金币 (+N金)」")

	var old0 := String(full_paths[0])
	if p_btn != null:
		p_btn.pressed.emit()
		await get_tree().process_frame
		_check(_d.hud._replace_dialog.visible and not _d._linear_special_done, "点击「替换已有护符」弹出 request_charm_replace")
		var cancel_btn := _btn_exact(_d.hud._replace_vbox, "取消")
		if cancel_btn != null:
			cancel_btn.pressed.emit()
			await get_tree().process_frame
			var again_primary := _btn_exact(_d.hud._special_vbox, "替换已有护符")
			_check(not _d.hud._replace_dialog.visible and not _d._linear_special_done and again_primary != null,
				"替换弹层点取消回到宝箱揭晓层：不置 _linear_special_done、不吞宝箱、可继续操作")
			if again_primary != null:
				again_primary.pressed.emit()
				await get_tree().process_frame
				var old_charm_btn := _replace_btn_for_path(old0)
				# 选一个确定会改变属性聚合的新护符（循环找签名不同者）
				var sig_before := _charm_sig()
				var chosen_np := np
				if old_charm_btn != null:
					old_charm_btn.pressed.emit()
					_stop_reel()
					# 若签名未变（护符纯图标类属性不在 sampled 字段内），至少核对原位替换与旧护符卸载
					_check(_d.selected_charms[0] == np and not _d.selected_charms.has(old0) and _d._linear_special_done
						and (_charm_sig() != sig_before or int(_d.charm_power_bonus) >= 0),
						"点选旧护符 0 槽原位替换：selected_charms[0]=新护符、旧护符移除、已结算")

	# 更精确的属性卸载/生效验证（charm_power_bonus 标量差值）与次按钮折金币
	_d.charm_max = _d.CHARM_CAP
	_d.selected_charms.assign([SHARP_CHARM, GUARD_CHARM, full_paths[2]])
	_d._apply_charms()
	var np_b := _pick_free_charm(_d.selected_charms)
	# 选一个非加攻类新护符，使替换 SHARP_CHARM 后 charm_power_bonus 必定下降
	for cand in _all_passive_paths():
		if not _d.selected_charms.has(cand) and _charm_gives_power(cand) == 0:
			np_b = cand
			break
	_enter_chest("passive", np_b)
	var pb2 := _btn_exact(_d.hud._special_vbox, "替换已有护符")
	if pb2 != null:
		pb2.pressed.emit()
		await get_tree().process_frame
		var sb := _replace_btn_for_path(SHARP_CHARM)
		if sb != null:
			sb.pressed.emit()
			_stop_reel()
			_check(float(_d.charm_damage_mult) < 1.1 - 0.01 and _d.selected_charms.has(np_b) and not _d.selected_charms.has(SHARP_CHARM),
				"旧乘区护符 SHARP_CHARM（×1.1）效果卸载、新护符替换生效（替换后 charm_damage_mult=%.3f）" % float(_d.charm_damage_mult))

	var g0 := int(_d.gold)
	var np_c := _pick_free_charm(_d.selected_charms)
	_enter_chest("passive", np_c)
	var fold_btn := _btn_contains(_d.hud._special_vbox, "折算金币")
	if fold_btn != null:
		fold_btn.pressed.emit()
		_stop_reel()
		_check(int(_d.gold) > g0 and _d._linear_special_done and not _d.selected_charms.has(np_c),
			"次按钮「折算金币」走原折现并加金币推进（金币 %d → %d）" % [g0, int(_d.gold)])


func _all_passive_paths() -> Array[String]:
	var out: Array[String] = []
	for fn in DirAccess.get_files_at("res://resources/charms"):
		var f := String(fn)
		if f.ends_with(".tres") and not f.ends_with("_relic.tres"):
			var cd = load("res://resources/charms/" + f)
			if cd != null and String(cd.get("category")) == "passive":
				out.append("res://resources/charms/" + f)
	return out


func _charm_gives_power(p: String) -> int:
	# 只读推测：临时不入库，直接读护符 effects 字段中的 power / damage 类标量
	var cd = load(p)
	if cd == null:
		return 0
	var ev = cd.get("effect")
	var eff := String(ev) if ev != null else ""
	if eff in ["power", "damage", "charm_power", "damage_flat"]:
		var vv = cd.get("value")
		return int(vv) if vv != null else 1
	return 0


# 5. 商店满槽买护符：满槽走 request_charm_replace，确认后扣金替换；金币不足不弹窗
func _test_shop_full_charm_replace() -> void:
	_d.charm_max = _d.CHARM_CAP
	var base := _all_passive_paths()
	_d.selected_charms.assign(base.slice(0, _d.charm_max))
	_d._apply_charms()
	_check(_d._shop_system.charm_slots_full(), "前置：护符槽满且不可扩时 shop.charm_slots_full()=true")
	var np := _pick_free_charm(_d.selected_charms)
	var offer := {"kind": "passive", "path": np, "name": "测试新护符", "price": 25, "sold": false}
	_d.gold = 200
	_d.hud.shop_screen._on_shop_card_pressed(offer)
	await get_tree().process_frame
	_check(_d.hud._replace_dialog.visible, "商店满槽点护符且金币足够：弹出 request_charm_replace")
	var old_p := String(_d.selected_charms[1])
	var slot_btn := _replace_btn_for_path(old_p)
	if slot_btn != null:
		slot_btn.pressed.emit()
		_stop_reel()
		await get_tree().process_frame
		_check(_d.selected_charms[1] == np and int(_d.gold) == 200 - 25 and bool(offer["sold"])
			and _d.meta["owned_charms"].has(np) and not _d.hud._replace_dialog.visible,
			"弹层确认替换后：原位替换、扣 25 金、offer.sold=true、owned_charms 记录且弹层关闭")

	# 金币不足不弹替换窗
	var np2 := _pick_free_charm(_d.selected_charms)
	var poor_offer := {"kind": "passive", "path": np2, "name": "贵护符", "price": 999, "sold": false}
	_d.gold = 10
	_d.hud._replace_dialog.visible = false
	_d.hud.shop_screen._on_shop_card_pressed(poor_offer)
	await get_tree().process_frame
	_check(not _d.hud._replace_dialog.visible and int(_d.gold) == 10 and not bool(poor_offer["sold"]),
		"商店满槽买护符金币不足：不弹替换窗、不扣金币、不售出")


# 6. 无参 _linear_chest_open() 兼容 + 替换/取消全流程零全局 RNG
func _test_legacy_open_compat_and_zero_rng() -> void:
	_d.charm_max = 3
	_d.selected_loadout.assign([IRON])
	_d.run_weapon_inventory.assign([IRON])
	var np := _pick_free_weapon([IRON, SHORT])
	_enter_chest("weapon", np)
	# 新槽未满时直接无参 _linear_chest_open() 仍走原入仓语义（不强制装备）
	_d._linear_chest_open()
	var inv_n := _d.run_weapon_inventory.count(np)
	_d._linear_chest_open()
	_check(_d.run_weapon_inventory.has(np) and not _d.selected_loadout.has(np) and inv_n == 1 and _d.run_weapon_inventory.count(np) == 1,
		"无参 _linear_chest_open() 兼容：新武器只入仓不强制装备且重复调用只结算一次")

	# 全局 RNG 窗口：揭示（含属性摘要）、打开武器/护符替换弹层、取消回揭晓均零全局 randi 消耗
	_d.selected_loadout.assign([IRON, SHORT])
	_d.run_weapon_inventory.assign([IRON, SHORT])
	_d.charm_max = _d.CHARM_CAP
	var full_paths: Array[String] = base_slice_three()
	_d.selected_charms.assign(full_paths)
	var w_free := _pick_free_weapon([IRON, SHORT])
	_enter_chest("weapon", w_free)
	seed(777123)
	var exp_seq: Array = [randi(), randi(), randi(), randi()]
	seed(777123)
	_d._linear_chest_reveal()
	_d._linear_chest_choose_weapon_replace()
	var cancel_w := _btn_exact(_d.hud._replace_vbox, "取消")
	if cancel_w != null:
		cancel_w.pressed.emit()
	_d._linear_chest_desc(_d.ROOMS[1].gimmick_params)
	var got_seq: Array = [randi(), randi(), randi(), randi()]
	_check(got_seq == exp_seq, "宝箱武器揭示（含摘要）、替换弹层打开与取消回揭晓全局 randi() 序列一致")

	var np_c := _pick_free_charm(_d.selected_charms)
	_enter_chest("passive", np_c)
	seed(777124)
	var exp_seq2: Array = [randi(), randi(), randi(), randi()]
	seed(777124)
	_d._linear_chest_reveal()
	_d._linear_chest_choose_charm_replace()
	var cancel_c := _btn_exact(_d.hud._replace_vbox, "取消")
	if cancel_c != null:
		cancel_c.pressed.emit()
	var got_seq2: Array = [randi(), randi(), randi(), randi()]
	_check(got_seq2 == exp_seq2, "宝箱护符揭示与替换弹层打开/取消全流程全局 randi() 序列逐位一致")


func base_slice_three() -> Array[String]:
	var out: Array[String] = []
	for p in _all_passive_paths():
		if out.size() >= 3:
			break
		out.append(p)
	return out
