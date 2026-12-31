extends Node

# ============================================================================
# W12 · 房位职责固定抽怪（A13）专项回归（2026-12-08）
#
# 口径（W0 §9 冻结）：
#   · 每幕 3 个普通位固定 base → build → operation；
#   · 每幕 2 个精英位固定 output → operation；
#   · BOSS 保留 boss_role 权重（fixed 6 / rotating 3 / hidden 2）；
#   · 抽怪只走本局专用流 duty_rng（shop_run_seed ^ 0x0D07），不消费全局 RNG；
#   · 不读取玩家强度/构筑做动态缩放；同一局同一房不重复。
#
# 断言：
#   A 同 forced_run_seed 两次构建逐字节一致（本进程）；打印签名供两次独立进程比对；
#   B 每幕房位职责符合固定表（身份 + 推导值，不写绝对数量）；
#   C 同局无重复房；
#   D 抽样前后全局随机流位置不变；
#   E ACT1–ACT3 的普通/精英房 duty 标签齐备（数据缺口=红）。
# ============================================================================

const SEED_A := 20261208
const SEED_B := 20261209
const NORMAL_DUTY_SEQ := ["base", "build", "operation"]
const ELITE_DUTY_SEQ := ["output", "operation"]

var _fails := 0
var _checks := 0
var _duel: DuelController


func _ok(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("W12DET FAIL: " + label)


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	var scene_res: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene_res.instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	# Sprint 6A 夹具：本契约守「常规房 + 真·最终」房序列与职责表，预置 12 常规首领击败记录（直写 meta 零 RNG）
	var wd_paths: Array[String] = _duel.regular_boss_paths()
	var wd_car: Dictionary = _duel.meta["career"] if _duel.meta.get("career", {}) is Dictionary else {}
	wd_car["bosses"] = wd_paths.duplicate()
	_duel.meta["career"] = wd_car

	_test_same_seed_identical()
	_test_duty_table()
	_test_no_duplicate_rooms()
	_test_no_global_rng()
	_test_duty_complete()

	_finish()


# 同 forced_run_seed + 同构筑 → 房序列逐字节一致；打印签名供跨进程比对。
func _test_same_seed_identical() -> void:
	var sig_a: Array[String] = _build_signature(SEED_A)
	var sig_b: Array[String] = _build_signature(SEED_A)
	_ok(sig_a == sig_b, "同 seed 两次构建房序列逐字节一致（%d 房）" % sig_a.size())
	_ok(sig_a.size() == 25, "整局房数 = 3×8 + 真·最终（实测 %d）" % sig_a.size())
	var digest_a: String = "\n".join(sig_a).sha256_text()
	var digest_b: String = "\n".join(sig_b).sha256_text()
	_ok(digest_a == digest_b, "同 seed 房序列签名一致（%s）" % digest_a.substr(0, 16))
	print("W12DET|SIG|%d|%s" % [SEED_A, digest_a])
	var sig_c: Array[String] = _build_signature(SEED_B)
	print("W12DET|SIG|%d|%s" % [SEED_B, "\n".join(sig_c).sha256_text()])
	_ok(sig_a != sig_c, "不同 seed 房序列不同（抽怪仍随 run seed 变化）")


# 每幕职责表：普通位 base→build→operation；精英位 output→operation。
func _test_duty_table() -> void:
	var rooms: Array[RoomData] = _build_rooms(SEED_A)
	var layout: Array = _duel.BALANCE.run_act_layout
	var acts: int = int(_duel.BALANCE.run_acts)
	for a in range(1, acts + 1):
		var base: int = (a - 1) * layout.size()
		var normal_seen := 0
		var elite_seen := 0
		var normal_duties: Array[String] = []
		var elite_duties: Array[String] = []
		for i in layout.size():
			var kind: String = String(layout[i])
			if kind != "normal" and kind != "elite":
				continue
			var r: RoomData = rooms[base + i]
			_ok(String(r.kind) == kind, "幕 %d 第 %d 位 kind=%s（实测 %s）" % [a, i + 1, kind, String(r.kind)])
			if kind == "normal":
				var want_n: String = NORMAL_DUTY_SEQ[normal_seen]
				_ok(String(r.duty) == want_n,
					"幕 %d 普通位 #%d duty=%s（实测 %s / %s）" % [a, normal_seen + 1, want_n, String(r.duty), String(r.name)])
				normal_duties.append(String(r.duty))
				normal_seen += 1
			else:
				var want_e: String = ELITE_DUTY_SEQ[elite_seen]
				_ok(String(r.duty) == want_e,
					"幕 %d 精英位 #%d duty=%s（实测 %s / %s）" % [a, elite_seen + 1, want_e, String(r.duty), String(r.name)])
				elite_duties.append(String(r.duty))
				elite_seen += 1
		# 推导值断言：实际槽位数量 = 职责表长度（不写死绝对数量）。
		_ok(normal_seen == NORMAL_DUTY_SEQ.size(),
			"幕 %d 普通位数 = 职责表长度（%d）" % [a, normal_seen])
		_ok(elite_seen == ELITE_DUTY_SEQ.size(),
			"幕 %d 精英位数 = 职责表长度（%d）" % [a, elite_seen])
		_ok(normal_duties == NORMAL_DUTY_SEQ, "幕 %d 普通职责序列 = %s（实测 %s）" % [a, str(NORMAL_DUTY_SEQ), str(normal_duties)])
		_ok(elite_duties == ELITE_DUTY_SEQ, "幕 %d 精英职责序列 = %s（实测 %s）" % [a, str(ELITE_DUTY_SEQ), str(elite_duties)])


# 同一局同一房不重复（resource_path 唯一）。
func _test_no_duplicate_rooms() -> void:
	var rooms: Array[RoomData] = _build_rooms(SEED_A)
	var seen := {}
	for r in rooms:
		var p: String = String(r.resource_path)
		if p == "":
			continue   # camp/special 哨兵无资源路径
		_ok(not seen.has(p), "同局房不重复：%s（%s）" % [String(r.name), p])
		seen[p] = true


# 抽样前后全局随机流位置不变（build_run 不消费全局 RNG）。
func _test_no_global_rng() -> void:
	_duel.forced_run_seed = SEED_A
	_duel._reset_run_state()
	seed(777)
	var before: int = randi()
	seed(777)
	var _rooms: Array[RoomData] = _duel._build_run()
	var after: int = randi()
	_ok(before == after, "抽怪前后全局随机流位置不变（%d vs %d）" % [before, after])


# ACT1–ACT3 普通/精英房 duty 齐备（none = 数据缺口）。
func _test_duty_complete() -> void:
	var missing: Array[String] = []
	for r in _duel.ALL_ROOMS:
		var k: String = String(r.kind)
		if k != "normal" and k != "elite":
			continue
		if String(r.duty) == "none" or String(r.duty) == "":
			missing.append("%s(%s)" % [String(r.name), String(r.resource_path)])
	_ok(missing.is_empty(), "普通/精英房 duty 齐备（缺口 %d：%s）" % [missing.size(), str(missing)])


func _build_rooms(seed_v: int) -> Array[RoomData]:
	_duel.forced_run_seed = seed_v
	_duel._reset_run_state()
	return _duel._build_run()


func _build_signature(seed_v: int) -> Array[String]:
	var rooms: Array[RoomData] = _build_rooms(seed_v)
	var sig: Array[String] = []
	for r in rooms:
		sig.append("%d|%s|%s|%s|%s" % [int(r.act), String(r.kind), String(r.duty), String(r.name), String(r.resource_path)])
	return sig


func _finish() -> void:
	print("W12DET|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
