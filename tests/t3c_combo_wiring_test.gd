extends Node

# ============================================================================
# T3-3 C 轮第 2 步：组合图鉴接线验收（D1 + B3）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3c_combo_wiring_test.tscn
# 2026-12-09 体验单：独立组合按钮/面板移除，入口改为 ESC 单覆盖菜单。
# 覆盖：
#   D1 旧入口按钮已移除；ESC 菜单默认关闭；间歇期商店 / 下一房按钮不受影响；
#      打开菜单 → 组合图鉴页取到整本目录（含 W07）；关闭后恢复暂停且不残留；
#      开/关前后 seed / enemy_hp / charge_points / turn_count 不变。
#   B3 图鉴不注入本轮结算态（matched_now 全 false）；evaluate 后 last_settlement_acc
#      非空且含 pattern_match / pattern_weapon；新局清空。
# ============================================================================

const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const DAGGER := "res://resources/weapon_templates/dagger.tres"
const SY_BLADE := "res://resources/symbols/iron_slash.tres"
const SY_FLAME_A := "res://resources/symbols/burn.tres"
const SY_FLAME_B := "res://resources/symbols/fire_slash.tres"

# 身份白名单：与 catalog 套件同口径。面板行数由资源推导，新增内容不红；
# 误删任一登记牌谱仍会红。
const REQUIRED_IDS := [
	"W01", "W02", "W03", "W04", "W05", "W06", "W07", "W08", "W09",
	"T01", "T02", "T03", "T04", "T05", "T06", "T07", "T08", "T09", "T10", "T11", "T12",
	"SIG_W01_FIRESWORD", "SIG_W01_FLAMESTAFF", "SIG_W01_INFERNO",
	"SIG_W02_GLACIER", "SIG_W02_ICEGUN", "SIG_W02_ICESTAFF", "SIG_W02_ZERO",
	"SIG_W03_REAPER", "SIG_W03_VENOMQUEEN",
	"SIG_W04_HOLYSWORD", "SIG_W04_SUNFORGED",
	"SIG_W05_ECLIPSE", "SIG_W05_NIGHT", "SIG_W06_EXECAXE",
	"SIG_W01_CINDERCLEAVER", "SIG_W02_FROZENSPEAR",
	"U01", "U02", "U03", "U04", "U05",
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
	await _run()
	print("T3CWIRE|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	var hud = _duel.hud
	# D1（体验单 2026-12-09）：独立组合按钮已移除，入口统一为 ESC 菜单。
	# 删除本身由 D3 全仓 grep 守，这里只断言新入口存在且默认关闭。
	var menu = hud.esc_menu
	_check(menu != null, "ESC 菜单已实例化")
	if menu == null:
		return
	_check(not menu.visible, "ESC 菜单默认关闭")

	# —— 进间歇期（真实入口）；商店 / 下一房按钮不受影响 ——
	_duel._enter_interroom(false)
	await get_tree().process_frame
	_check(_duel.in_interroom, "已进入房间歇态")
	_check(hud.interroom_next_btn.visible, "间歇期：下一房按钮可见（商店只能经商店房进入）")
	_check(not hud.has_method("set_shop_button_text"), "常驻商店按钮入口已删除（D 组）")
	_check(hud.get_node_or_null("Margin/Content/TopBar/ShopBtn") == null,
		"TopBar 不再挂常驻商店按钮（商店只经房间）")
	_check(not menu.visible, "间歇期：ESC 菜单仍关闭（不自动打开）")

	# —— ESC 打开菜单 → 组合图鉴页（只读快照）——
	var seed0: int = _duel._reward_system._loot.seed_value()
	var hp0: int = int(_duel.enemy_hp)
	var charge0: int = int(_duel.charge_points)
	var turn0: int = int(_duel.turn_count)

	_check(hud.open_esc_menu(), "ESC 菜单可打开")
	_check(menu.visible and _duel.get_tree().paused, "菜单打开且树暂停")
	menu.show_page("combo")
	_check(menu.current_page == "combo", "切到组合图鉴页")
	_check(menu.combo_tabs.visible, "组合页显示 W/T/G/U 分页")
	var rows: Array[Dictionary] = menu.combo_rows
	# 行数从资源推导（非归档 PatternData + G 系合成行），与 catalog 套件同口径。
	# 扩容自动跟随；误删由 REQUIRED_IDS 白名单兜住。
	var pattern_count := 0
	for p in (_duel._pattern_system.all_patterns() as Array):
		if p != null and not bool(p.get("archived")) and String(p.track) != "retired":
			pattern_count += 1
	var expected_rows := pattern_count + ComboCatalog.G_ROWS.size()
	_check(rows.size() == expected_rows,
		"图鉴行数 == 资源推导值（%d PatternData + %d G，实测 %d）" % [
			pattern_count, ComboCatalog.G_ROWS.size(), rows.size()])
	var row_ids := {}
	for r in rows:
		row_ids[String(r.get("id", ""))] = true
	var missing: Array[String] = []
	for rid in REQUIRED_IDS:
		if not row_ids.has(rid):
			missing.append(rid)
	_check(missing.is_empty(),
		"身份白名单：%d 个登记 id 全在图鉴（缺 %s）" % [REQUIRED_IDS.size(), str(missing)])
	var texts: Array[String] = menu.rendered_texts
	var has_w07 := false
	for t in texts:
		if t.contains("强化燃刃"):
			has_w07 = true
			break
	_check(has_w07, "W 武器页含 W07「强化燃刃」行")
	# B3：图鉴不注入本轮结算态——所有行 matched_now=false。
	var matched := 0
	for r in rows:
		if bool(r.get("matched_now", false)):
			matched += 1
	_check(matched == 0, "图鉴无盘面预测（matched_now 行数 %d）" % matched)

	_check(_duel._reward_system._loot.seed_value() == seed0, "打开菜单不消耗 RNG（seed %d）" % seed0)
	_check(int(_duel.enemy_hp) == hp0, "打开菜单不改 enemy_hp（%d）" % hp0)
	_check(int(_duel.charge_points) == charge0, "打开菜单不改 charge_points（%d）" % charge0)
	_check(int(_duel.turn_count) == turn0, "打开菜单不推进回合（turn %d）" % turn0)

	# —— 关闭菜单：恢复暂停、不残留 ——
	menu.close()
	await get_tree().process_frame
	_check(not menu.visible, "close() 后菜单隐藏")
	_check(not _duel.get_tree().paused, "close() 后恢复非暂停")
	_check(menu.combo_rows.is_empty(), "关闭后组合快照清空（无残留）")
	_check(menu.rendered_texts.is_empty(), "关闭后页面文本清空（无残留）")
	_check(_duel._reward_system._loot.seed_value() == seed0, "关闭菜单不消耗 RNG（seed %d）" % seed0)
	_check(int(_duel.enemy_hp) == hp0, "关闭菜单不改 enemy_hp（%d）" % hp0)
	_check(int(_duel.charge_points) == charge0, "关闭菜单不改 charge_points（%d）" % charge0)
	_check(int(_duel.turn_count) == turn0, "关闭菜单不推进回合（turn %d）" % turn0)

	# —— B3：上一 SPIN 的只读结算快照 ——
	await _test_last_settlement_acc()


func _test_last_settlement_acc() -> void:
	_check(_duel.last_settlement_acc.is_empty(), "开局 last_settlement_acc 为空")
	# 构造 W07 落线（同 t3b T9 口径）：iron_slash + burn + fire_slash，来源 iron_sword。
	_duel.selected_loadout.clear()
	_duel.selected_loadout.append(IRON_SWORD)
	_duel.selected_loadout.append(DAGGER)
	_duel._build_pool(_duel.selected_loadout)
	_duel._sync_pattern_source_meta()
	_duel.frozen_cols.clear()
	var syms: Array = [SY_BLADE, SY_FLAME_A, SY_FLAME_B]
	for rr in 3:
		_duel.grid[rr][0] = load(String(syms[rr]))
		_duel.grid_elem[rr][0] = "none"
		_duel.reel_system._set_grid_src(rr, 0, "iron_sword")
	_duel.enemy_hp = 300
	_duel.enemy_hp_max = 300
	_duel.enemy_armor = 10
	_duel.enemy_status.clear()
	_duel.player_hp = _duel.player_hp_max
	_duel.player_shield = 0
	_duel.charge_points = 0
	_duel.turn_count = 1
	_duel.enemy_intent.clear()
	seed(12345)
	await _duel.combat.evaluate()

	var acc: Dictionary = _duel.last_settlement_acc
	_check(not acc.is_empty(), "evaluate 后 last_settlement_acc 非空")
	_check(acc.has("pattern_match") and acc.has("pattern_weapon"),
		"快照含 pattern_match / pattern_weapon 键（实测 %s）" % str(acc.keys()))
	_check(String(acc.get("pattern_weapon", "")) == "W07",
		"快照 pattern_weapon == W07（实测 %s）" % String(acc.get("pattern_weapon", "")))
	_check(acc.has("lines") and acc.has("dmg"), "快照含 lines / dmg 结算字段")

	_duel._reset_run_state()
	_check(_duel.last_settlement_acc.is_empty(), "_reset_run_state 后 last_settlement_acc 为空")
