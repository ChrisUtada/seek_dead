extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# T3 冻结列契约（2026-12-01）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3_frozen_column_contract_test.tscn
#
# 背景：生产里有两处「冻结列不参与」规则，此前只有负向证据——27 个测试各自
# 调 clear() 以免被它搞红，没有一条断言它真的生效。本套件用生产路径正向验证：
#   combat_system.gd    if p[0] in _ctrl.frozen_cols: continue      → 整列跳过
#   pattern_matcher.gd  entry["valid"] = not (col in ctrl.frozen_cols)
#
# 覆盖：
#   A1-1 冻结第 2 列 → 只结算 2 格（不是 3）
#   A1-2 三列同符号、其中一列冻结 → 不成三连
#   A1-3 cards_from_grid 里冻结列那张卡 valid=false，且三条件规则不成立
#   A1-4 反例：同一盘面不冻结 → 3 格、三连成立、三条件规则成立
#
# 同一盘面、同一入口，两次结算只有 frozen_cols 不同——这是本套件的判别力来源。
# 只读生产路径（_phase_symbols / cards_from_grid / solve_rule），不重新实现跳过逻辑。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const FIRE_SRC := "fire_sword"
const FROZEN_COL := 1

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await _run()
	print("FROZENCOL|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		return
	# 盘面固定：三列同一伤害符号、同一来源。两次结算只有 frozen_cols 不同。
	var board := _same_board()

	# 冻结态
	var frozen_acc: Dictionary = _settle(board, [FROZEN_COL])
	var frozen_cells := _counted(frozen_acc)
	_check(frozen_cells == 2, "A1-1 冻结第 %d 列后只结算 2 格（实测 %d）"
		% [FROZEN_COL + 1, frozen_cells])
	_check(not bool(frozen_acc.get("triple", false)), "A1-2 冻结一列后不成立三连（实测 triple=%s）"
		% str(bool(frozen_acc.get("triple", false))))

	var cards: Array = MATCHER.cards_from_grid(_duel)
	var idx := _payline_index_of(FROZEN_COL)
	_check(cards.size() == 3, "A1-3 赔付线仍是 3 张卡（实测 %d）" % cards.size())
	var frozen_valid := true
	if idx >= 0 and idx < cards.size():
		frozen_valid = bool(cards[idx].get("valid", true))
	_check(idx >= 0 and not frozen_valid, "A1-3 冻结列卡片 valid=false（第 %d 列，实测 %s）"
		% [FROZEN_COL + 1, str(frozen_valid)])
	_check(not MATCHER.solve_rule(cards, _three_rule()), "A1-3 冻结后三条件规则不成立")

	# 反例：同一盘面不冻结
	var open_acc: Dictionary = _settle(board, [])
	var open_cells := _counted(open_acc)
	_check(open_cells == 3, "A1-4 不冻结时三格全部结算（实测 %d）" % open_cells)
	_check(bool(open_acc.get("triple", false)), "A1-4 不冻结时同符号三连成立")
	var open_cards: Array = MATCHER.cards_from_grid(_duel)
	_check(MATCHER.solve_rule(open_cards, _three_rule()), "A1-4 不冻结时三条件规则成立")


# 三列同一伤害符号、同一来源的盘面。
func _same_board() -> Array:
	return [[FIRE_SLASH, "fire", FIRE_SRC], [FIRE_SLASH, "fire", FIRE_SRC],
		[FIRE_SLASH, "fire", FIRE_SRC]]


# 三条件规则：三张都是同一符号。
func _three_rule() -> Dictionary:
	return {"all": [{"sym": FIRE_SLASH}, {"sym": FIRE_SLASH}, {"sym": FIRE_SLASH}]}


# 本回合实际进入 counts 的格数（冻结列不会出现）。
func _counted(acc: Dictionary) -> int:
	var n := 0
	for key in acc.get("counts", {}):
		n += int(acc["counts"][key][2])
	return n


# 赔付线上某列对应的卡片下标（cards_from_grid 按 PAYLINES 顺序产出）。
func _payline_index_of(col: int) -> int:
	var pl: Array = _duel.PAYLINES[0]
	for i in pl.size():
		if int(pl[i][0]) == col:
			return i
	return -1


# 直接摆三格再走生产结算阶段。frozen 为显式声明的初始冻结列：
# 不声明就依赖 _boot() 随机房间的残留状态，正是本轮假红的来源。
func _settle(entries: Array, frozen: Array) -> Dictionary:
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.enemy_hp = 500
	_duel.enemy_hp_max = 500
	_duel.player_hp = 500
	_duel.player_hp_max = 500
	_duel.player_shield = 0
	_duel.charge_points = 0
	_duel._eval_adv = false
	_duel._eval_dis = false
	_duel._charge_elem_counts = {}
	_duel.frozen_cols.assign(frozen)
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	for r in 3:
		if r < entries.size():
			var e: Array = entries[r]
			_duel.grid[r][0] = load(String(e[0]))
			_duel.grid_elem[r][0] = String(e[1])
			_duel.reel_system._set_grid_src(r, 0, String(e[2]))
		else:
			_duel.grid[r][0] = DuelController.GOLD_SYMBOL
			_duel.grid_elem[r][0] = "none"
			_duel.reel_system._set_grid_src(r, 0, "")
	# setup 自检（只打印、不计 checks）：声明的冻结列必须原样生效。
	if _duel.frozen_cols != frozen:
		print("FROZENCOL|SETUP|frozen_cols 期望 %s 实际 %s"
			% [str(frozen), str(_duel.frozen_cols)])
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	_duel.combat._phase_defense(acc)
	_duel.combat._phase_attack(acc["counts"], acc)
	return acc


func _boot() -> void:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel.selected_skills.clear()
	_duel.growth.perk_ids.clear()
	_duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(_duel)
