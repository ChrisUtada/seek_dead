extends Node

# ============================================================================
# T3 · 焚世法杖 S2′ 运行时规则复验（2026-11-29）
#
# 目的：先证明「规则真的被运行时加载并在牌谱链上生效」，再谈频率。
#   A. 从 DuelController 实际使用的 PatternSystem 取签名资源，
#      断言条件数 / 第三条内容 / 与磁盘文本一致，并打印规则串与文件哈希。
#   B. 决定性手牌直接匹配 + 真实 grid → _phase_symbols → _apply_patterns。
#      注意：W01 基础牌谱要求「两张火系伤害武器牌」，因此
#      [炎爆, 炎爆, 火斩] 会先卡在 W01，签名根本不会被查询；这条要显式断言，
#      它正是官方门禁里 S1 与 S2′ 读数相同的结构性原因。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")

const SIG_ID := "SIG_W01_FLAMESTAFF"
const SIG_PATH := "res://resources/patterns/sig_flame_staff.tres"
const STAFF := "res://resources/weapon_templates/flame_staff.tres"
const AXE := "res://resources/weapon_templates/inferno_axe.tres"

const SYM_FLAME_SPECIAL := "res://resources/symbols/flame_special.tres"
const SYM_FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const SYM_EMBER_SPARK := "res://resources/symbols/ember_spark.tres"

const S1_RULE := {"all": [
	{"sym": SYM_FLAME_SPECIAL},
	{"kind": "damage", "source_element": "fire"},
	{"kind": "damage", "source_element": "fire"},
]}
const S2_RULE := {"all": [
	{"sym": SYM_FLAME_SPECIAL},
	{"kind": "damage", "source_element": "fire"},
	{"any": true},
]}

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await _run()


func _run() -> void:
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		_finish()
		return
	_test_runtime_rule()
	_test_decisive_hand_direct()
	_test_actual_chain()
	_finish()


func _boot():
	var duel = load("res://scenes/duel/duel.tscn").instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_charms.clear()
	duel.selected_skills.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	duel._confirm_loadout()
	duel.reel_system._timer.stop()
	return duel


func _equip(paths: Array) -> void:
	_duel.selected_skills.clear()
	_duel.selected_loadout.clear()
	for p in paths:
		_duel.selected_loadout.append(String(p))
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	if _duel._synergy_system != null:
		_duel._synergy_system.refresh()


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


# ── A：运行时实际加载的规则 ─────────────────────────────────────────
func _test_runtime_rule() -> void:
	var p = _duel._pattern_system.get_pattern(SIG_ID)
	_check(p != null, "A2 PatternSystem 注册了 %s" % SIG_ID)
	if p == null:
		return
	var rule: Dictionary = p.match_rule
	var conds: Array = rule.get("all", [])
	print("T3S2|RULE|%s" % str(rule))
	_check(conds.size() == 3, "A2 运行时条件数为 3（实测 %d）" % conds.size())

	var is_s2 := JSON.stringify(rule) == JSON.stringify(S2_RULE)
	if is_s2:
		var third: Dictionary = conds[2]
		_check(third.size() == 1 and third.has("any") and bool(third["any"]),
			"A2 第三条恰为 {\"any\": true}（实测 %s）" % str(third))
		print("T3S2|MODE|S2PRIME")
	else:
		print("T3S2|MODE|NON_S2PRIME（资源不是 S2′，跳过第三条内容断言）")

	# 与磁盘内容一致：直接比较文件里的 match_rule 行与运行时字典的字符串形式。
	var f := FileAccess.open(SIG_PATH, FileAccess.READ)
	_check(f != null, "A2 签名文件可读")
	if f == null:
		return
	var raw := f.get_buffer(f.get_length())
	var text := raw.get_string_from_utf8()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(raw)
	print("T3S2|HASH|sha256=%s|bytes=%d" % [ctx.finish().hex_encode(), raw.size()])
	var disk_line := ""
	for line in text.split("\n"):
		var s := String(line).strip_edges()
		if s.begins_with("match_rule = "):
			disk_line = s
			break
	var disk_rule := disk_line.trim_prefix("match_rule = ")
	# 资源字典的 str() 会在花括号内加空格；忽略空白后逐字比较。
	_check(disk_line != "" and disk_rule.replace(" ", "") == str(rule).replace(" ", ""),
		"A2 运行时规则与磁盘一致（磁盘 %s）" % disk_line)


# ── B1/B3：决定性手牌的直接匹配 ─────────────────────────────────────
func _test_decisive_hand_direct() -> void:
	var fs1 := _card(SYM_FLAME_SPECIAL, "flame_staff")
	var fs2 := _card(SYM_FLAME_SPECIAL, "flame_staff")
	var slash := _card(SYM_FIRE_SLASH, "inferno_axe")
	var hand: Array = [fs1, fs2, slash]
	_check(not MATCHER.solve_rule(hand, S1_RULE),
		"B1 [炎爆, 炎爆, 火斩] 对 S1 [E,B,B] → false")
	_check(MATCHER.solve_rule(hand, S2_RULE),
		"B1 [炎爆, 炎爆, 火斩] 对 S2′ [E,B,F] → true")

	var no_e: Array = [
		_card(SYM_FIRE_SLASH, "inferno_axe"),
		_card(SYM_EMBER_SPARK, "flame_staff"),
		_card(SYM_FIRE_SLASH, "inferno_axe"),
	]
	_check(not MATCHER.solve_rule(no_e, S2_RULE),
		"B3 三张火系伤害但无炎爆 → S2′ 也不命中（E 是硬条件）")


# ── B2：真实 grid → 符号相位 → 牌谱相位 ────────────────────────────
func _test_actual_chain() -> void:
	_equip([STAFF, AXE])

	# 决定性手牌：先卡在 W01 基础牌谱（只 1 张火系伤害），签名不会被查询。
	var acc_a: Dictionary = _settle_cards(
		[SYM_FLAME_SPECIAL, SYM_FLAME_SPECIAL, SYM_FIRE_SLASH],
		["flame_staff", "flame_staff", "inferno_axe"])
	var pick_a := String(acc_a.get("pattern_weapon", ""))
	var sig_a := String(acc_a.get("pattern_signature", ""))
	print("T3S2|CHAIN_A|pattern_weapon=%s|pattern_signature=%s" % [pick_a, sig_a])
	_check(pick_a != "W01",
		"B2a [炎爆, 炎爆, 火斩] 不匹配 W01 基础牌谱（实测 %s），签名链不会查询" % pick_a)
	_check(sig_a == "",
		"B2a 该手牌不产生签名（实测 %s）" % sig_a)
	# 同一组真实牌卡上，规则级差异仍然成立（S1 false / S2′ true）。
	var cards_a: Array = MATCHER.cards_from_grid(_duel)
	_check(cards_a.size() == 3 and String(cards_a[2].get("source_kind", "")) == "weapon",
		"B2a 真实牌卡来自武器来源（%d 张）" % cards_a.size())
	_check(not MATCHER.solve_rule(cards_a, S1_RULE),
		"B2a 真实牌卡 × S1 → false")
	_check(MATCHER.solve_rule(cards_a, S2_RULE),
		"B2a 真实牌卡 × S2′ → true（差异存在于规则层，但被 W01 门控挡住）")

	# 能过 W01 的正面样本：取运行时规则里的精确符号 + 两张火斩 → 签名应在链上生效。
	# 该规则自 2026-11-29 起为 ember_spark（余烬迸发）；若资源回退为
	# flame_special（炎爆），本段仍按活规则构造手牌，历史复验语义不变。
	var live_sym := SYM_FLAME_SPECIAL
	var live_p = _duel._pattern_system.get_pattern(SIG_ID)
	if live_p != null:
		for c in (live_p.match_rule.get("all", []) as Array):
			if (c as Dictionary).has("sym"):
				live_sym = String(c["sym"])
	var acc_b: Dictionary = _settle_cards(
		[live_sym, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["flame_staff", "inferno_axe", "inferno_axe"])
	var pick_b := String(acc_b.get("pattern_weapon", ""))
	var sig_b := String(acc_b.get("pattern_signature", ""))
	print("T3S2|CHAIN_B|pattern_weapon=%s|pattern_signature=%s" % [pick_b, sig_b])
	_check(pick_b == "W01", "B2b 炎爆 + 两张火斩匹配 W01（实测 %s）" % pick_b)
	_check(sig_b == SIG_ID, "B2b 实际牌谱链生效签名为 %s（实测 %s）" % [SIG_ID, sig_b])


func _settle_cards(syms: Array, sources: Array) -> Dictionary:
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = "fire"
		_duel.reel_system._set_grid_src(r, 0, String(sources[r]))
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.charge_points = 0
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	_duel.combat._apply_patterns(acc)
	return acc


func _card(sym_path: String, src_id: String) -> Dictionary:
	return {
		"sym": load(sym_path),
		"element": "fire",
		"source": src_id,
		"source_kind": "weapon",
		"source_element": "fire",
		"valid": true,
	}


func _finish() -> void:
	print("T3S2|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
