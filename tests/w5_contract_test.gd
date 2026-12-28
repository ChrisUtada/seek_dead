extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# W5 契约测试（2026-12-06）：自损审计 / 软狂暴 / 读数字段 / 常驻状态 HUD
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/w5_contract_test.tscn
#
# 覆盖：
#   A 自损审计：全仓 enemy_hp 写入点归类（仅唯一出口允许机制自损）+ 三点 HP=1 钳制
#   B 递增数值（P0-1）：普通 7 起 +35%/级、精英 9 起 +30%/级、Boss 11 起 +20%/级，每 2 回合 +1 级且无上限；显式起算
#   C 单源与预告：enemy_attack_effective 含狂暴；HUD 预告 == 实际承伤；DoT 不吃狂暴
#   D 不重置：阶段钩子跳变后等级不归零（等级纯由 turn_count 推导）
#   E 埋点正确：attack/jam/steal 计数、连续非攻击、干扰计数、CSV 列齐
#   F probe 可复现：同种子两次独立进程运行的 CSV 逐字节一致（列齐 §3.1）
#   G HUD/R5：SPIN 前同调横幅；狂暴/污染/呪语常驻；无状态不占位
# ============================================================================

const ACID_GIMMICK := preload("res://scripts/battle/gimmicks/acid_bomb_gimmick.gd")
const BIPOLAR_GIMMICK := preload("res://scripts/battle/gimmicks/bipolar_phase_gimmick.gd")
const TELEMETRY_SCRIPT := preload("res://scripts/systems/run_telemetry.gd")
const FIRE_PATH := "res://resources/symbols/fire_slash.tres"
const HEAL_PATH := "res://resources/symbols/heal.tres"

# 允许的 enemy_hp 写入形态（唯一出口 / 伤害闸口 / 血锁 / 治疗 / 房间初始化 / 快照）。
const ALLOWED_WRITES := [
	"var enemy_hp = ",
	"enemy_hp = enemy_hp_max",
	"enemy_hp = maxi(0, ",
	"enemy_hp = hp_now",
	"enemy_hp = maxi(1, before - dmg)",
	# W11b F4（2026-12-08）：自损先写「本次伤害后的 HP（可为 0）」再同步阶段、最后钳 1。
	"enemy_hp = maxi(0, before - dmg)",
	"enemy_hp = maxi(1, enemy_hp)",
	"enemy_hp = maxi(floor_v, enemy_hp)",
	"enemy_hp = maxi(1, ctrl.enemy_hp)",
	"enemy_hp = mini(",
	"s.enemy_hp = ctrl.enemy_hp",
]

var _checks := 0
var _fails := 0
var _ctrl: DuelController
var _fire: SymbolData
var _heal: SymbolData


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_ctrl = await _boot()
	if _ctrl == null:
		print("W5C|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_fire = load(FIRE_PATH)
	_heal = load(HEAL_PATH)
	_test_a_audit()
	_test_a_clamp_points()
	_test_b_enrage_values()
	_test_c_single_source()
	_test_d_no_reset()
	_test_e_telemetry()
	await _test_f_probe_repro()
	_test_g_hud()
	await _test_h_live_enrage()
	_test_p01_uncapped_curve()
	_test_p01_atkdown_and_pierce_table()
	_test_p01_no_heavy_promotion()
	_test_p01_boss_and_p3_exempt()
	await _test_p01_preview_eq_settlement()
	_test_p01_zero_rng()
	print("---")
	print("W5C|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 自损审计
# ---------------------------------------------------------------------------
func _test_a_audit() -> void:
	var re := RegEx.new()
	re.compile("(?<![A-Za-z0-9_])enemy_hp\\s*(=|-=|\\+=)")
	var total := 0
	var bad: Array[String] = []
	for path in _all_gd("res://scripts"):
		var text := FileAccess.get_file_as_string(path)
		var lines := text.split("\n")
		for i in lines.size():
			var line := String(lines[i])
			if line.strip_edges().begins_with("#"):
				continue
			if re.search(line) == null:
				continue
			total += 1
			if not _write_allowed(line):
				bad.append("%s:%d %s" % [path, i + 1, line.strip_edges()])
	_check(total >= 6, "审计覆盖 enemy_hp 写入点 ≥6（实测 %d）" % total)
	_check(bad.is_empty(), "enemy_hp 写入点全部落入允许形态；违规=%s" % str(bad))
	# 唯一出口存在且签名正确
	_check(_ctrl.has_method("enemy_self_damage"), "唯一自损出口 enemy_self_damage 存在")


func _write_allowed(line: String) -> bool:
	for a in ALLOWED_WRITES:
		if line.contains(String(a)):
			return true
	return false


func _test_a_clamp_points() -> void:
	# 1) enemy_self_damage_after（湮灭领主/使徒）
	_use_room("normal")
	_ctrl.enemy_hp_max = 100
	_ctrl.enemy_hp = 1
	_ctrl.game_state = DuelController.FlowState.PLAYING
	_ctrl.enemy_self_damage_after = 10
	_ctrl.enemy_system._resolve_self_damage_after()
	_check(int(_ctrl.enemy_hp) == 1, "自损 after 路径：HP=1 自损后仍为 1")
	_check(_ctrl.game_state == DuelController.FlowState.PLAYING, "自损 after 路径：不触发判胜")
	# 2) acid_bomb 献祭
	_use_room("normal")
	_ctrl.ROOMS[0].gimmick_params = {"self_damage_every": 1, "self_damage_pct": 0.5}
	var acid = ACID_GIMMICK.new()
	acid.on_room_start(_ctrl)
	_ctrl.enemy_hp_max = 100
	_ctrl.enemy_hp = 1
	acid.on_turn_begin(_ctrl)
	_check(int(_ctrl.enemy_hp) == 1, "酸弹献祭：HP=1 自损后仍为 1")
	_check(_ctrl.game_state == DuelController.FlowState.PLAYING, "酸弹献祭：不触发判胜")
	# 3) bipolar 躁狂
	_use_room("boss")
	var bipolar = BIPOLAR_GIMMICK.new()
	bipolar.on_room_start(_ctrl)
	_ctrl.enemy_hp_max = 100
	_ctrl.enemy_hp = 1
	bipolar.on_turn_begin(_ctrl)
	_check(int(_ctrl.enemy_hp) == 1, "躁狂自损：HP=1 自损后仍为 1")
	_check(_ctrl.game_state == DuelController.FlowState.PLAYING, "躁狂自损：不触发判胜")


# ---------------------------------------------------------------------------
# B · 狂暴数值
# ---------------------------------------------------------------------------
func _test_b_enrage_values() -> void:
	_check(_lv("normal", 6) == 0, "普通第 6 回合 Lv0")
	_check(_lv("normal", 7) == 1, "普通第 7 回合 Lv1")
	_check(_lv("normal", 8) == 1, "普通第 8 回合仍 Lv1（每 2 回合 +1）")
	_check(_lv("normal", 9) == 2, "普通第 9 回合 Lv2")
	_check(_lv("normal", 11) == 3, "普通第 11 回合 Lv3")
	_check(_lv("normal", 15) == 5, "普通第 15 回合 Lv5")
	_check(_lv("normal", 40) == 17, "普通第 40 回合 Lv17（无封顶）")
	_check(_lv("normal", 107) == 51, "普通第 107 回合 Lv51（无封顶）")
	_check(_lv("elite", 8) == 0, "精英第 8 回合 Lv0")
	_check(_lv("elite", 9) == 1, "精英第 9 回合 Lv1")
	_check(_lv("elite", 11) == 2, "精英第 11 回合 Lv2")
	_check(_lv("elite", 19) == 6, "精英第 19 回合 Lv6")
	_check(_lv("elite", 40) == 16, "精英第 40 回合 Lv16（无封顶）")
	_use_room("normal")
	_ctrl.turn_count = 7
	_check(abs(_ctrl.enrage_mult() - 1.35) < 0.0001, "普通 Lv1 = 1.35×（实测 %.4f）" % _ctrl.enrage_mult())
	_ctrl.turn_count = 15
	_check(abs(_ctrl.enrage_mult() - 2.75) < 0.0001, "普通 Lv5 = 2.75×（实测 %.4f）" % _ctrl.enrage_mult())
	_use_room("elite")
	_ctrl.turn_count = 9
	_check(abs(_ctrl.enrage_mult() - 1.30) < 0.0001, "精英 Lv1 = 1.30×（实测 %.4f）" % _ctrl.enrage_mult())
	_ctrl.turn_count = 19
	_check(abs(_ctrl.enrage_mult() - 2.80) < 0.0001, "精英 Lv6 = 2.80×（实测 %.4f）" % _ctrl.enrage_mult())
	var r := _use_room("normal")
	r.enrage_start_turn = 5
	_ctrl.turn_count = 4
	_check(_ctrl.enrage_level() == 0, "显式起算 5：第 4 回合 Lv0")
	_ctrl.turn_count = 5
	_check(_ctrl.enrage_level() == 1, "显式起算 5：第 5 回合 Lv1")
	_check(int(_ctrl.enrage_start_turn()) == 5, "显式起算值被读取")
	_use_room("normal")
	_check(_ctrl.enrage_start_turn() == 7, "normal 默认起算 7")
	_use_room("elite")
	_check(_ctrl.enrage_start_turn() == 9, "elite 默认起算 9")
	var br := _use_room("boss")
	_check(_ctrl.enrage_start_turn() == 11, "boss 默认起算 11（常规 Boss 与 hero_shadow P1/P2 同档）")
	br.enrage_start_turn = 4
	_ctrl.turn_count = 4
	_check(_ctrl.enrage_level() == 1, "Boss 显式 enrage_start_turn=4 同样生效")

func _lv(kind: String, turn: int) -> int:
	_use_room(kind)
	_ctrl.turn_count = turn
	return _ctrl.enrage_level()


# ---------------------------------------------------------------------------
# C · 单源与预告
# ---------------------------------------------------------------------------
func _test_c_single_source() -> void:
	_use_room("normal")
	_ctrl.turn_count = 7
	_ctrl.enemy_atk = 20
	var eff: int = _ctrl.combat.enemy_attack_effective(20)
	_check(eff == 27, "enemy_attack_effective 含递增：20×1.35→27（实测 %d）" % eff)
	var eff_no: int = _ctrl.combat.enemy_attack_effective(20, false)
	_check(eff_no == 20, "include_enrage=false 不含狂暴（实测 %d）" % eff_no)
	# HUD 预告（同一真源）
	_ctrl.enemy_intent = {"data": _ctrl.status_system.intent_def("attack"), "type": "attack", "value": 20}
	_ctrl.player_hp_max = 100
	_ctrl.player_hp = 100
	_ctrl.player_shield = 0
	_ctrl.debuffs.reset()
	_ctrl.hud._refresh_meta()
	_check(_ctrl.hud.enemy_intent_label.text.contains("27"),
		"HUD 预告值 == 27（实测「%s」）" % _ctrl.hud.enemy_intent_label.text)
	# 实际结算 == 预告
	_ctrl.combat.enemy_deal_damage(20, "attack")
	_check(int(_ctrl.player_hp) == 73, "实际承伤 27（100→%d）" % int(_ctrl.player_hp))
	# DoT/反弹不吃「基础 ATK」倍率
	_ctrl.player_hp = 100
	_ctrl.player_shield = 0
	_ctrl.combat.enemy_deal_damage(20, "dot", "☣ 测试")
	_check(int(_ctrl.player_hp) == 80, "DoT 不吃狂暴（100→%d）" % int(_ctrl.player_hp))


# ---------------------------------------------------------------------------
# D · 不重置
# ---------------------------------------------------------------------------
func _test_d_no_reset() -> void:
	_use_room("normal")
	_ctrl.turn_count = 9
	_check(_ctrl.enrage_level() == 2, "跳变前 Lv2")
	var g = BIPOLAR_GIMMICK.new()
	_ctrl.current_gimmick = g
	g.on_room_start(_ctrl)
	g.on_turn_begin(_ctrl)   # 模拟阶段钩子改写 boss_atk_mult
	_check(_ctrl.enrage_level() == 2, "阶段钩子执行后等级不归零（仍 Lv2）")
	_ctrl.current_gimmick = null
	# Boss 递增期同样纯由 turn_count 推导，不被阶段钩子重置
	var br := _use_room("boss")
	br.enrage_start_turn = 1
	_ctrl.turn_count = 30
	_check(_ctrl.enrage_level() == 15, "Boss 房显式起算 turn=30 → Lv15（%d）" % _ctrl.enrage_level())
	_check(abs(_ctrl.enrage_mult() - 4.0) < 0.0001, "Boss Lv15 倍率 = 1+15×0.2 = 4.0（%.4f）" % _ctrl.enrage_mult())


# ---------------------------------------------------------------------------
# E · 埋点
# ---------------------------------------------------------------------------
func _test_e_telemetry() -> void:
	_use_room("normal")
	_ctrl.player_hp_max = 1000
	_ctrl.player_hp = 1000
	_ctrl.player_shield = 0
	_ctrl.enemy_atk = 1
	var t = _ctrl._telemetry
	t.reset()
	t.on_room_start("tele_room", 1, "normal")
	_ctrl.enemy_intent = {"type": "attack", "value": 1}
	_ctrl.enemy_system.take_turn(false)
	_ctrl.enemy_intent = {"type": "jam", "reel": 0}
	_ctrl.enemy_system.take_turn(false)
	_ctrl.enemy_intent = {"type": "steal", "reel": 1}
	_ctrl.enemy_system.take_turn(false)
	for i in 3:
		t.on_turn(false)
	# 附加计数（不经过战斗，直接验证字段）
	t.on_forced_attack("streak")
	t.on_forced_attack("mult")
	t.on_interf_purified("jam")
	t.on_interf_applied("jam")
	t.on_attune_result(true)
	t.on_attune_result(false)
	t.on_confuse_self_damage(7)
	t.on_enemy_self_damage(5)
	t.on_enemy_self_damage(3)
	t.sample_player_hp(50, 100)
	t.sample_player_hp(70, 100)
	t.on_kill(4)
	t.on_room_clear()
	_check(t.room_rows.size() == 1, "每房落一行（实测 %d）" % t.room_rows.size())
	if t.room_rows.is_empty():
		return
	var row: Dictionary = t.room_rows[0]
	_check(int(row["actions_attack"]) == 1, "actions_attack=1")
	_check(int(row["actions_jam"]) == 1, "actions_jam=1")
	_check(int(row["actions_steal"]) == 1, "actions_steal=1")
	_check(int(row["turns"]) == 3, "turns=3")
	_check(int(row["max_non_attack_streak"]) == 2, "最长连续非攻击=2（实测 %d）" % int(row["max_non_attack_streak"]))
	_check(abs(float(row["non_attack_ratio"]) - 2.0 / 3.0) < 0.001,
		"non_attack_ratio=2/3（实测 %.4f）" % float(row["non_attack_ratio"]))
	_check(int(row["interf_cast"]) == 2, "interf_cast=2")
	_check(int(row["interf_purified"]) == 1, "interf_purified=1")
	_check(int(row["interf_applied"]) == 1, "interf_applied=1")
	_check(int(row["forced_attack_streak"]) == 1 and int(row["forced_attack_mult"]) == 1,
		"forced_attack 按原因分列")
	_check(int(row["attune_success"]) == 1 and int(row["attune_fail"]) == 1, "attune success/fail 分列")
	_check(int(row["confuse_self_damage"]) == 7, "confuse_self_damage=7")
	_check(int(row["enemy_self_damage_total"]) == 8 and int(row["enemy_self_damage_count"]) == 2,
		"自损合计 8 / 2 次")
	_check(int(row["killed_turn"]) == 4, "killed_turn=4")
	_check(abs(float(row["player_min_hp_ratio"]) - 0.5) < 0.001, "最低血线取最小 0.5")
	# 列齐 §3.1
	var header: String = t.room_csv_header()
	var cols := header.split(",")
	_check(cols.size() == TELEMETRY_SCRIPT.ROOM_CSV_COLUMNS.size(), "CSV 列数 == %d" % TELEMETRY_SCRIPT.ROOM_CSV_COLUMNS.size())
	for c in TELEMETRY_SCRIPT.ROOM_CSV_COLUMNS:
		_check(row.has(c), "行含列 %s" % c)
	t.reset()


# ---------------------------------------------------------------------------
# F · probe 可复现
# ---------------------------------------------------------------------------
func _test_f_probe_repro() -> void:
	# 复现性按验收口径在「独立进程」上验证：同一种子跑两次真实 CLI，
	# 读回同一份 CSV 逐字节比较。进程内连跑两局会因两次战斗之间
	# UI/演出对全局随机流的消耗不同而产生非战斗语义差异，不能代表 CLI 读数。
	var proj := ProjectSettings.globalize_path("res://")
	if proj.ends_with("/") or proj.ends_with("\\"):
		proj = proj.substr(0, proj.length() - 1)
	var csv_path := "res://docs/baseline/enemy_pressure_%s/seed_4242.csv" % Time.get_date_string_from_system()
	var args := PackedStringArray([
		"--headless", "--fixed-fps", "60", "--path", proj,
		"res://tools/enemy_pressure_probe.tscn", "--",
		"--seeds=4242", "--rooms=1", "--build=s3",
	])
	var csv1 := await _run_probe_process(args)
	var csv2 := await _run_probe_process(args)
	var file_csv := FileAccess.get_file_as_string(csv_path)
	_check(not csv1.is_empty(), "probe 首次独立进程运行写入 CSV")
	_check(not csv2.is_empty(), "probe 第二次独立进程运行写入 CSV")
	_check(csv1 != "" and csv1 == csv2, "同种子两次独立进程 CSV 逐字节一致")
	_check(file_csv == csv2, "CSV 落盘内容与第二次运行一致（%s）" % csv_path)
	var lines := csv2.strip_edges().split("\n")
	_check(lines.size() >= 2, "probe CSV 含表头与至少 1 行数据（%d 行）" % lines.size())
	if lines.size() >= 1:
		var cols := lines[0].split(",")
		for c in TELEMETRY_SCRIPT.ROOM_CSV_COLUMNS:
			_check(cols.has(String(c)), "probe CSV 含列 %s" % c)
	_check(lines.size() >= 2 and lines[1].split(",").size() == TELEMETRY_SCRIPT.ROOM_CSV_COLUMNS.size(),
		"probe 数据行列数与表头一致")


# 跑一次真实 probe 子进程，成功退出后返回本次落盘的 CSV 文本；超时/失败返回空串。
func _run_probe_process(args: PackedStringArray) -> String:
	var csv_path := "res://docs/baseline/enemy_pressure_%s/seed_4242.csv" % Time.get_date_string_from_system()
	# 先删旧文件：子进程若中途失败，读到的空串必须是真的没写成，而不是上一次的残留。
	if FileAccess.file_exists(csv_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(csv_path))
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		_check(false, "probe 子进程启动失败")
		return ""
	var deadline := Time.get_ticks_msec() + 300000
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if OS.is_process_running(pid):
		OS.kill(pid)
		_check(false, "probe 子进程超时（300s）")
		return ""
	var code := OS.get_process_exit_code(pid)
	_check(code == 0, "probe 子进程退出码 0（实际 %d）" % code)
	return FileAccess.get_file_as_string(csv_path)


# ---------------------------------------------------------------------------
# G · HUD / R5
# ---------------------------------------------------------------------------
func _test_g_hud() -> void:
	_use_room("normal")
	_ctrl.pending_attune = true
	_ctrl.reel_system.reel_stopped.clear()
	_ctrl.hud._refresh_meta()
	_check(_ctrl.hud.attune_banner.visible, "SPIN 前同调横幅可见")
	_check(_ctrl.hud.attune_banner.text.contains("同调"), "SPIN 前横幅文案含「同调」（「%s」）" % _ctrl.hud.attune_banner.text)
	# 前两列失谐即显示（不等第三列）
	_ctrl.pending_attune = true
	for c in 3:
		_ctrl.grid[c][0] = _fire
		_ctrl.grid_elem[c][0] = "fire"
	_ctrl.grid[1][0] = _heal
	_ctrl.grid_elem[1][0] = "none"
	_ctrl.reel_system.reel_stopped.clear()
	_ctrl.reel_system.reel_stopped.append(true)
	_ctrl.reel_system.reel_stopped.append(true)
	_ctrl.reel_system.reel_stopped.append(false)
	_ctrl.hud._refresh_attune_banner()
	_check(_ctrl.hud.attune_banner.text == "本轮已失谐", "前两列失谐即显示「本轮已失谐」（「%s」）" % _ctrl.hud.attune_banner.text)
	_ctrl.pending_attune = false
	_ctrl.reel_system.reel_stopped.clear()
	# 常驻压力状态
	_use_room("normal")
	_ctrl.turn_count = 7
	_ctrl.current_gimmick = null
	_ctrl.boss_trash = 0
	_ctrl.boss_atk_mult = 1.0
	_ctrl.hud._refresh_meta()
	_check(_ctrl.hud.enemy_mechanic_label.visible, "狂暴时机制行可见")
	_check(_ctrl.hud.enemy_mechanic_label.text.contains("狂暴 Lv.1"), "显示「狂暴 Lv.1」（「%s」）" % _ctrl.hud.enemy_mechanic_label.text)
	_ctrl.boss_trash = 5
	_ctrl.boss_atk_mult = 1.5
	_ctrl.hud._refresh_meta()
	_check(_ctrl.hud.enemy_mechanic_label.text.contains("深渊污染 5"), "显示深渊污染")
	_check(_ctrl.hud.enemy_mechanic_label.text.contains("呪语"), "显示呪语强化")
	# 无状态不占位
	_ctrl.turn_count = 1
	_ctrl.boss_trash = 0
	_ctrl.boss_atk_mult = 1.0
	_ctrl.hud._refresh_meta()
	_check(not _ctrl.hud.enemy_mechanic_label.visible and _ctrl.hud.enemy_mechanic_label.text == "",
		"无狂暴/污染/呪语时不占位")
	# R5：真正的 SPIN 入口必须自己刷新横幅（W4 的教训是只在 _refresh_cell/_refresh_meta 刷新，
	# 上一拍没动格子时就会显示旧状态）。这里先把横幅打脏，再走 turn_flow.on_spin_pressed。
	_use_room("normal")
	_ctrl.pending_attune = true
	_ctrl.reel_system.reel_stopped.clear()
	_ctrl.hud.attune_banner.visible = false
	_ctrl.hud.attune_banner.text = ""
	_ctrl._busy = false
	_ctrl._on_spin_pressed()
	_check(_ctrl.hud.attune_banner.visible, "R5：SPIN 入口已刷新同调横幅")
	_check(_ctrl.hud.attune_banner.text.contains("同调"),
		"R5：SPIN 入口横幅文案正确（「%s」）" % _ctrl.hud.attune_banner.text)


# ---------------------------------------------------------------------------
# 辅助
# ---------------------------------------------------------------------------
func _use_room(kind: String) -> RoomData:
	var r := RoomData.new()
	r.kind = kind
	r.act = 1
	r.name = "fake_w5"
	r.element = "none"
	r.intent_cycle.append("attack")
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(r)
	_ctrl.room_index = 0
	_ctrl.current_room = r
	_ctrl.turn_count = 1
	_ctrl.boss_atk_mult = 1.0
	_ctrl.boss_trash = 0
	_ctrl.enemy_status.clear()
	_ctrl.debuffs.reset()
	_ctrl.player_status.clear()
	_ctrl.player_hp_max = 100
	_ctrl.player_hp = 100
	_ctrl.player_shield = 0
	_ctrl._pattern_enemy_atk_mult = 1.0
	_ctrl.enemy_atk = 20
	_ctrl.enemy_hp_max = 100
	_ctrl.enemy_hp = 100
	_ctrl.enemy_intent = {}
	_ctrl.pending_attune = false
	_ctrl.current_gimmick = null
	_ctrl.game_state = DuelController.FlowState.PLAYING
	return r


func _all_gd(root: String) -> Array[String]:
	var out: Array[String] = []
	var stack: Array[String] = [root]
	while not stack.is_empty():
		var d: String = stack.pop_back()
		var dir := DirAccess.open(d)
		if dir == null:
			continue
		for f in dir.get_files():
			if f.ends_with(".gd"):
				out.append(d + "/" + f)
		for dn in dir.get_directories():
			stack.append(d + "/" + dn)
	return out


# ---------------------------------------------------------------------------
# H · W12/R6（2026-12-08）· 软狂暴真局覆盖
# 真实普通房打满 7 回合、精英房打满 9 回合；软狂暴必须真实触发，
# 且同时写入 HUD 机制行与意图预告（预告值 == enemy_attack_effective 含狂暴）。
# 夹具护栏：god HP 防死亡、player_dmg_mult=0 防敌人提前死亡；不改敌人数值。
# ---------------------------------------------------------------------------
func _test_h_live_enrage() -> void:
	await _live_enrage_case("res://resources/rooms/riftsoul_wanderer.tres", "normal", 7)
	await _live_enrage_case("res://resources/rooms/annihilation_lord.tres", "elite", 9)


func _live_enrage_case(path: String, kind: String, start_turn: int) -> void:
	var room: RoomData = load(path)
	_check(room != null and String(room.kind) == kind, "%s 真局加载真实房（%s）" % [kind, path])
	if room == null:
		return
	var bal: Resource = DuelController.BALANCE
	var orig_mult: float = float(bal.get("player_dmg_mult"))
	bal.set("player_dmg_mult", 0.0)
	var orig_hp_max: int = int(_ctrl.player_hp_max)
	_ctrl.player_hp_max = 1000000
	_ctrl.player_hp = 1000000
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(room)
	_ctrl.start_room_data(room, 0, 0, false)
	_ctrl.game_state = DuelController.FlowState.PLAYING
	_ctrl._busy = false
	# 测试实例局部 HP 护栏：防 DoT/穿透核爆等非 player_dmg_mult 乘区伤害在起算回合前磨死敌人（不改 .tres 数值）。
	_ctrl.enemy_hp_max = maxi(int(_ctrl.enemy_hp_max), 60000)
	_ctrl.enemy_hp = _ctrl.enemy_hp_max
	var hp_before: int = int(_ctrl.enemy_hp)

	var reached := await _drive_live_to_turn(start_turn)
	_check(reached, "%s 真局打到第 %d 回合（turn=%d）" % [kind, start_turn, int(_ctrl.turn_count)])
	_check(int(_ctrl.turn_count) >= start_turn, "%s 真实回合数 ≥ 起算回合（%d≥%d）" % [kind, int(_ctrl.turn_count), start_turn])
	_check(int(_ctrl.enemy_hp) > 0 and int(_ctrl.enemy_hp) <= hp_before,
		"%s 敌人活到起算回合（HP %d→%d；DoT 照常结算）" % [kind, hp_before, int(_ctrl.enemy_hp)])
	var lv: int = _ctrl.enrage_level()
	_check(lv >= 1, "%s 起算后软狂暴 Lv≥1（实测 Lv%d）" % [kind, lv])
	_check(_ctrl.enrage_mult() > 1.0, "%s 狂暴倍率 > 1（%.3f）" % [kind, _ctrl.enrage_mult()])
	_check(_ctrl.enrage_start_turn() == start_turn, "%s 起算回合 = %d" % [kind, start_turn])

	_ctrl.hud._refresh_meta()
	var mech: String = String(_ctrl.hud.enemy_mechanic_label.text)
	_check(mech.contains("狂暴 Lv.%d" % lv), "%s HUD 机制行写入狂暴 Lv.%d（%s）" % [kind, lv, mech])

	var intent_ok := await _ensure_live_attack_intent()
	_check(intent_ok, "%s 起算后出现直接攻击/重击意图" % kind)
	if intent_ok:
		var raw: int = int(_ctrl.state.enemy_intent.get("value", 0))
		var shown: int = _ctrl.combat.enemy_attack_effective(raw)
		var no_enrage: int = _ctrl.combat.enemy_attack_effective(raw, false)
		var label: String = String(_ctrl.hud.enemy_intent_label.text)
		_check(shown > no_enrage, "%s 意图真实伤害含狂暴（%d>%d）" % [kind, shown, no_enrage])
		_check(label.contains(str(shown)), "%s 意图预告显示真实值 %d（%s）" % [kind, shown, label])

	bal.set("player_dmg_mult", orig_mult)
	_ctrl.player_hp_max = orig_hp_max
	_ctrl.player_hp = orig_hp_max


func _drive_live_to_turn(target: int) -> bool:
	var guard := 0
	while int(_ctrl.turn_count) < target and guard < 80:
		if _ctrl.game_state != DuelController.FlowState.PLAYING:
			return false
		if not await _live_one_turn():
			return false
		guard += 1
	return true


func _ensure_live_attack_intent() -> bool:
	for i in 3:
		var t: String = String(_ctrl.state.enemy_intent.get("type", "none"))
		if t == "attack" or t == "heavy" or t == "double" or t == "rule":
			return true
		if _ctrl.game_state != DuelController.FlowState.PLAYING:
			return false
		if not await _live_one_turn():
			return false
		_ctrl.hud._refresh_meta()
	return false


func _live_one_turn() -> bool:
	var before: int = int(_ctrl.turn_count)
	_ctrl._on_spin_pressed()
	var waited := 0
	var started := false
	while waited < 600:
		await get_tree().process_frame
		waited += 1
		if _ctrl.game_state != DuelController.FlowState.PLAYING:
			return true
		if _ctrl.reel_system.spinning:
			started = true
			_ctrl._on_spin_button_pressed()
		elif started and not _ctrl._busy:
			return true
		elif int(_ctrl.turn_count) != before and not _ctrl._busy:
			return true
	return false


func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	if scene == null:
		return null
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	await get_tree().process_frame
	return duel


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		printerr("FAIL  " + msg)

# ============================================================================
# P0-1 无封顶递增重击 · 六项定向契约
# ============================================================================
func _p01_room(kind: String) -> RoomData:
	var r := _use_room(kind)
	_ctrl.peaceful_win = false
	_ctrl.current_gimmick = null
	_ctrl.ward_element = "none"
	_ctrl.charm_thorns = 0.0
	_ctrl._pattern_enemy_atk_mult = 1.0
	_ctrl.boss_atk_mult = 1.0
	_ctrl.in_interroom = false
	_ctrl.hud.set_interroom_enabled(false)
	_ctrl.intent_director.begin_room()
	return r


func _p01_real_room(path: String) -> RoomData:
	var r: RoomData = load(path)
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(r)
	_ctrl.room_index = 0
	_ctrl.current_room = r
	_ctrl.current_act = int(r.act)
	_ctrl.turn_count = 1
	_ctrl.enemy_hp_max = 5000
	_ctrl.enemy_hp = 5000
	_ctrl.current_gimmick = null
	_ctrl.peaceful_win = false
	_ctrl.ward_element = "none"
	_ctrl.charm_thorns = 0.0
	_ctrl.boss_atk_mult = 1.0
	_ctrl.enemy_intent = {}
	_ctrl.enemy_status.clear()
	_ctrl.debuffs.reset()
	_ctrl.in_interroom = false
	_ctrl.hud.set_interroom_enabled(false)
	_ctrl.intent_director.begin_room()
	return r


# ① 无封顶递增：normal 35% / elite 30% / boss 20%，lv 公式无上限与显式覆盖
func _test_p01_uncapped_curve() -> void:
	for case_k in [["normal", 7, 0.35], ["elite", 9, 0.30], ["boss", 11, 0.20]]:
		var kind := String(case_k[0])
		var start := int(case_k[1])
		var step := float(case_k[2])
		_p01_room(kind)
		var curve_ok := true
		for t in [start - 1, start, start + 2, start + 10, 60, 120, 240]:
			_ctrl.turn_count = int(t)
			var want_lv: int = maxi(0, int(floor(float(int(t) - start) / 2.0)) + 1)
			var want_mult := 1.0 + float(want_lv) * step
			if _ctrl.enrage_level() != want_lv or absf(_ctrl.enrage_mult() - want_mult) > 0.0001:
				curve_ok = false
		_check(curve_ok, "P0-1 ① %s 从第 %d 回合每 2 回合 +1 级、步长 %.2f 且无上限" % [kind, start, step])
	_p01_room("normal")
	_ctrl.turn_count = 60
	var lv_before: int = _ctrl.enrage_level()
	_ctrl.boss_atk_mult = 1.5
	_check(_ctrl.enrage_level() == lv_before, "P0-1 ① 等级纯由 turn_count 推导，与倍率/外部写入无关")


# ② 满霜毒不抵消（单源加法式公式）+ 穿盾阈值表 + DoT 不吃递增/穿盾
func _test_p01_atkdown_and_pierce_table() -> void:
	for kind in ["normal", "elite"]:
		_p01_room(kind)
		var start: int = _ctrl.enrage_start_turn()
		var want := {1: 0.0, 2: 0.0, 3: 0.25, 4: 0.40, 5: 0.60, 6: 0.65, 7: 0.70, 9: 0.80, 15: 0.80}
		var ok_p := true
		for lv in want.keys():
			_ctrl.turn_count = start + 2 * (int(lv) - 1)
			if absf(_ctrl.enrage_pierce_pct() - float(want[lv])) > 0.0001:
				ok_p = false
		_check(ok_p, "P0-1 ② %s 穿盾档位 0/0/25/40/60…80%% 全部精确" % kind)
	_p01_room("boss")
	var bwant := {1: 0.0, 2: 0.0, 3: 0.0, 4: 0.25, 5: 0.40, 6: 0.60, 7: 0.65, 10: 0.80, 20: 0.80}
	var bok := true
	for lv2 in bwant.keys():
		_ctrl.turn_count = 11 + 2 * (int(lv2) - 1)
		if absf(_ctrl.enrage_pierce_pct() - float(bwant[lv2])) > 0.0001:
			bok = false
	_check(bok, "P0-1 ② Boss 穿盾档位 lv<4=0 / lv4=25 / lv5=40 / lv6+=60…80%% 全部精确")

	# 满霜/毒 atk_down = 0.5，普通 Lv.3（enrage_mult = 2.05）→ 有效系数 0.5 + 1.05 = 1.55
	_p01_room("normal")
	_ctrl.turn_count = 11   # lv = 3
	_ctrl.enemy_status = {"frost": 5, "poison": 5}
	_ctrl.enemy_atk = 100
	_check(_ctrl.enrage_level() == 3 and absf(_ctrl.enrage_mult() - 2.05) < 0.0001, "P0-1 ② 夹具确认普通 Lv.3")
	var eff_yes: int = _ctrl.combat.enemy_attack_effective(100, true)
	var eff_no: int = _ctrl.combat.enemy_attack_effective(100, false)
	_check(eff_yes == 155 and eff_no == 50, "P0-1 ② 满霜毒 Lv.3 系数 0.5+1.05=1.55（实 %d），DoT 侧 %d" % [eff_yes, eff_no])
	# lv == 0 退化原公式
	_ctrl.turn_count = 1
	_check(_ctrl.combat.enemy_attack_effective(100, true) == 50, "P0-1 ② lv==0 时公式退化为原 atk_down 公式")

	# DoT 即使高 Lv 也不吃穿盾与递增（护盾正常抵扣，player_enrage_pierce 不变）
	_p01_room("normal")
	_ctrl.turn_count = 41
	_ctrl.enemy_status = {"poison": 3}
	_ctrl.player_hp = 10000
	_ctrl.player_hp_max = 10000
	_ctrl.player_shield = 200
	_ctrl.damage_preview.reset(_ctrl.turn_count)
	var pv_pe0: int = int(_ctrl.damage_preview.player_enrage_pierce)
	_ctrl.combat.enemy_deal_damage(100, "dot", "☣ 测试毒")
	var pv_dot = _ctrl.damage_preview
	_check(int(pv_dot.player_enrage_pierce) == pv_pe0 and int(pv_dot.player_pierce_bypass) == 0,
		"P0-1 ② 高 Lv 下 DoT 不穿递增盾也不吃递增伤害")


# ③ 附录无 heavy 房间全部可自动升格、节拍 ≥2、none/非攻击不升格、零重拍连升
func _test_p01_no_heavy_promotion() -> void:
	var no_heavy_ids := [
		"a1_trickster_dark", "corrupted_slime", "toxin_spore", "a1_hexer_none", "frost_bat", "rust_blind_bat", "a1_swarm_ice",
		"a1_elite_caster_poison", "humus_worm",
		"defiled_scribe", "beguiling_lantern", "a2_swarm_fire", "void_whisperer", "a2_caster_poison", "a2_striker_dark",
		"maze_whisperer",
		"a3_swarm_poison", "a3_caster_ice", "riftsoul_wanderer", "a3_trickster_dark",
	]
	var all_ok := true
	var promoted_count := 0
	for cid in no_heavy_ids:
		var rp := "res://resources/rooms/%s.tres" % String(cid)
		var room := _p01_real_room(rp)
		_check(room != null and not room.intent_cycle.has("heavy"), "P0-1 ③ %s 房间无 heavy 循环配置" % cid)
		var intents_have_heavy := false
		if room.intent_cycle.is_empty():
			for it in room.intents:
				if String(it.resource_path).get_file() == "heavy.tres":
					intents_have_heavy = true
		if intents_have_heavy:
			all_ok = false
		# 让房间处在递增期（若该房 turn 8/11 未到则推进至对应起算后）
		var start := _ctrl.enrage_start_turn()
		_ctrl.turn_count = start + 2
		_ctrl.enemy_intent = {"type": "attack", "value": int(_ctrl.enemy_atk)}
		_ctrl.intent_director.note_executed("attack")
		_ctrl.intent_director.note_executed("attack")
		var res: Dictionary = _ctrl.intent_director.finalize(_ctrl.enemy_intent)
		var sd_h: IntentData = _ctrl.status_system.intent_def("heavy")
		var want_v := int(round(float(_ctrl.enemy_atk) * (float(sd_h.value_mult) if sd_h != null else 2.0)))
		if String(res.get("type", "")) == "heavy" and int(res.get("value", 0)) == want_v:
			promoted_count += 1
		else:
			all_ok = false
		# 刚执行过一次 heavy 后：下一拍 attack 不连升（节拍 since_heavy=0 <2）
		_ctrl.intent_director.note_executed("heavy")
		_ctrl.enemy_intent = {"type": "attack", "value": int(_ctrl.enemy_atk)}
		var next_res: Dictionary = _ctrl.intent_director.finalize(_ctrl.enemy_intent)
		if String(next_res.get("type", "")) != "attack":
			all_ok = false
	_check(promoted_count == 20, "P0-1 ③ 附录全部 20 个非最终无 heavy 房间均按节拍升格为 heavy（%d/20）" % promoted_count)
	_check(all_ok, "P0-1 ③ 无 heavy 资源核验、节拍防连升与数值全部符合规格")

	# none / 干扰拍绝不升格为 heavy
	_p01_room("normal")
	_ctrl.turn_count = 20
	_ctrl.intent_director.note_executed("attack")
	_ctrl.intent_director.note_executed("attack")
	var r_none: Dictionary = _ctrl.intent_director.finalize({"type": "none", "value": 0})
	var r_jam: Dictionary = _ctrl.intent_director.finalize({"type": "jam", "value": 0})
	_check(String(r_none.get("type", "")) == "none" and String(r_jam.get("type", "")) == "jam",
		"P0-1 ③ none / 非攻击拍不被升格")


# ④ 常规 Boss 递增 + hero_shadow P1/P2 递增、P3 三条件豁免与不升格
func _test_p01_boss_and_p3_exempt() -> void:
	var b := _p01_real_room("res://resources/rooms/abyss_watcher.tres")
	_ctrl.turn_count = 10
	var l10 := _ctrl.enrage_level()
	_ctrl.turn_count = 11
	var l11 := _ctrl.enrage_level()
	var m11 := _ctrl.enrage_mult()
	_ctrl.turn_count = 13
	_check(l10 == 0 and l11 == 1 and absf(m11 - 1.20) < 0.0001 and _ctrl.enrage_level() == 2 and absf(_ctrl.enrage_mult() - 1.40) < 0.0001,
		"P0-1 ④ 常规 Boss（%s）第 11 回合起 +20%%/级递增" % String(b.name))

	# hero_shadow 真实房间进入 P1/P2（gimmick 实例化），再真实跨 20% 阈值进 P3
	var hr: RoomData = load("res://resources/rooms/hero_shadow.tres")
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(hr)
	_ctrl.room_index = 0
	_ctrl.start_room_data(hr, 0, 8, true)
	_ctrl.game_state = DuelController.FlowState.PLAYING
	_ctrl._busy = false
	_ctrl.turn_count = 21
	var p12_lv: int = _ctrl.enrage_level()
	_ctrl.enemy_hp = maxi(1, int(floor(float(_ctrl.enemy_hp_max) * 0.19)))
	if _ctrl.current_gimmick != null and _ctrl.current_gimmick.has_method("sync_phase_before_clamp"):
		_ctrl.current_gimmick.sync_phase_before_clamp(_ctrl)
	# 直接校验 gimmick _phase3 已置位（sync_phase_before_clamp 内部同步 P3）
	var is_p3: bool = (_ctrl.current_gimmick.get("_phase3") == true) if _ctrl.current_gimmick != null else false
	_check(p12_lv >= 5 and is_p3, "P0-1 ④ hero_shadow P1/P2 按 Boss 档递增（turn21 lv=%d）且 HP<20%% 进入 P3（%s）" % [p12_lv, str(is_p3)])
	_ctrl.turn_count = 80
	_check(_ctrl.enrage_level() == 0 and is_equal_approx(_ctrl.enrage_mult(), 1.0) and is_equal_approx(_ctrl.enrage_pierce_pct(), 0.0),
		"P0-1 ④ P3（_phase3）恒 Lv.0 / mult 1.0 / 穿盾 0")
	# P3 即使构造 attack 基线也不升格
	_ctrl.intent_director.note_executed("attack")
	_ctrl.intent_director.note_executed("attack")
	_ctrl.intent_director.note_executed("attack")
	_ctrl.enemy_intent = {"type": "attack", "value": int(_ctrl.enemy_atk)}
	var p3_fin: Dictionary = _ctrl.intent_director.finalize(_ctrl.enemy_intent)
	_check(String(p3_fin.get("type", "")) == "attack", "P0-1 ④ P3 下不触发 heavy 升格")
	# 另外两条豁免判据：enemy_intent.peace 与 peaceful_win 各自独立成立
	_ctrl.current_gimmick = null
	_ctrl.enemy_intent = {"type": "none", "peace": true}
	var peace_lv: int = _ctrl.enrage_level()
	_ctrl.enemy_intent = {}
	_ctrl.peaceful_win = true
	var won_lv: int = _ctrl.enrage_level()
	_check(peace_lv == 0 and won_lv == 0, "P0-1 ④ peace 拍 / peaceful_win 单独触发 P3 豁免均恒 Lv.0")
	_ctrl.peaceful_win = false
	_p01_room("normal")


# ⑤ 预告值 == 结算总伤（含穿盾拆分，三档护盾余量全覆盖）
func _test_p01_preview_eq_settlement() -> void:
	for case_s in [["normal", 11, 0.25], ["normal", 13, 0.40], ["normal", 15, 0.60], ["boss", 17, 0.25], ["boss", 21, 0.60]]:
		var kind := String(case_s[0])
		var t := int(case_s[1])
		var pct_w := float(case_s[2])
		_p01_room(kind)
		_ctrl.turn_count = t
		_ctrl.enemy_status = {"frost": 4, "poison": 2}
		var raw := 80
		_check(absf(_ctrl.enrage_pierce_pct() - pct_w) < 0.0001, "P0-1 ⑤ 夹具穿盾率校验 %.2f" % pct_w)
		_ctrl.enemy_intent = {"type": "heavy", "data": _ctrl.status_system.intent_def("heavy"), "value": raw}
		_ctrl.enemy_hp = 5000
		_ctrl.enemy_hp_max = 5000
		_ctrl.enemy_armor = 0
		_ctrl.invalidate_state()
		for sh_mult in [0.0, 0.5, 3.0]:
			_ctrl.player_hp_max = 100000
			_ctrl.player_hp = 100000
			var preview: int = _ctrl.combat.enemy_attack_effective(raw, true)
			_ctrl.player_shield = int(round(float(preview) * float(sh_mult)))
			_ctrl.hud._refresh_meta()
			var hud_num_ok: bool = String(_ctrl.hud.enemy_intent_label.text).contains(str(preview))
			var stage_txt := String(_ctrl.hud.enemy_stage_intent_label.text)
			_ctrl.damage_preview.reset(_ctrl.turn_count)
			var hp0 := int(_ctrl.player_hp)
			var sh0 := int(_ctrl.player_shield)
			_ctrl.combat.enemy_deal_damage(raw, "attack", "", "none")
			var sh_lost := sh0 - int(_ctrl.player_shield)
			var hp_lost := hp0 - int(_ctrl.player_hp)
			var want_pierce := int(round(float(preview) * pct_w))
			var pv = _ctrl.damage_preview
			_check(hud_num_ok and stage_txt == str(preview), "P0-1 ⑤ 头顶极简无框数字与行预告同源等于 %d（stage「%s」）" % [preview, stage_txt])
			_check(sh_lost + hp_lost == preview, "P0-1 ⑤ 预告 %d == 结算总伤 %d（盾损 %d + HP 损 %d，护盾系数 %.1f）" % [preview, sh_lost + hp_lost, sh_lost, hp_lost, float(sh_mult)])
			_check(int(pv.player_enrage_pierce) == want_pierce and int(pv.player_shield_blocked) + int(pv.player_hp_loss) == preview,
				"P0-1 ⑤ damage_preview 记录穿盾分量 %d 且总账平衡（实 %d）" % [want_pierce, int(pv.player_enrage_pierce)])


# ⑥ 零全局 RNG 污染：递增/穿盾查询、升格 finalize、HUD 预览刷新均不消耗全局 RNG
func _test_p01_zero_rng() -> void:
	seed(20261228)
	var expect_next: float = randf()
	seed(20261228)
	var r := _p01_room("normal")
	for t in range(1, 40):
		_ctrl.turn_count = t
		_ctrl.enrage_level()
		_ctrl.enrage_mult()
		_ctrl.enrage_pierce_pct()
		_ctrl.combat.enemy_attack_effective(int(_ctrl.enemy_atk), true)
		_ctrl.enemy_intent = {"type": "attack", "value": int(_ctrl.enemy_atk)}
		if t % 3 == 0:
			_ctrl.intent_director.note_executed("attack")
			_ctrl.intent_director.note_executed("attack")
			_ctrl.intent_director.finalize(_ctrl.enemy_intent)
		_ctrl.invalidate_state()
		_ctrl.hud._refresh_meta()
	var got_next: float = randf()
	_check(is_equal_approx(got_next, expect_next), "P0-1 ⑥ 递增/升格/HUD 展示全程零全局 RNG 消耗")
	_p01_room("normal")
