class_name RouteReel
extends RefCounted

# ============================================================================
# RouteReel — 路线横向单带转轮纯逻辑（2026-12-27）
# 独立于战斗三列 ReelClock/ReelSystem：不读写战斗 grid/RNG/结算。
# 位置为连续格坐标：position = initial_phase + ∫speed dt（分段闭式积分，帧率无关）。
# 落点唯一口径：floori(fposmod(position, n) + 0.5) % n，与 ReelClock.index_for_position 一致。
# ============================================================================

const LOCK_SECONDS := 0.35
const LOCK_MIN_CELLS := 1.5
const ABSORB_SECONDS := 0.12

var route_kind: String = "enemy"        # "enemy" | "special"
var cells: Array = []                    # [{cell_id, kind, room_path, special_kind, title, art_path}]
var initial_phase: float = 0.0
var position: float = 0.0
var elapsed: float = 0.0
var speed: float = 0.0
var stop_speed: float = 0.0
var state: String = "idle"               # "idle" | "spinning" | "absorbing" | "stopped"
var stopped_index: int = -1
var chosen: Dictionary = {}
var frozen: bool = false
var preset: String = "control"

var _absorb_t: float = 0.0
var _absorb_from: float = 0.0
var _absorb_target: float = 0.0


static func speed_spec(kind: String, preset_name: String) -> Dictionary:
	var readable := preset_name == "readable"
	if kind == "special":
		return {"v0": 6.0, "t1": 1.0, "t2": 4.5, "vmax": 8.2 if readable else 10.0}
	return {"v0": 4.5, "t1": 1.5, "t2": 6.0, "vmax": 6.8 if readable else 8.0}


func setup(kind: String, cell_list: Array, phase: float, preset_name: String = "control") -> void:
	route_kind = kind
	cells = cell_list.duplicate(true)
	initial_phase = phase
	position = phase
	elapsed = 0.0
	speed = 0.0
	state = "idle"
	stopped_index = -1
	chosen = {}
	frozen = true
	preset = preset_name
	_absorb_t = 0.0
	_absorb_from = 0.0
	_absorb_target = 0.0


func _spec() -> Dictionary:
	return speed_spec(route_kind, preset)


func speed_at(t: float) -> float:
	if t <= 0.0:
		return 0.0
	var s := _spec()
	var v0: float = s["v0"]
	var t1: float = s["t1"]
	var t2: float = s["t2"]
	var vmax: float = s["vmax"]
	if t <= t1:
		return v0
	if t >= t2:
		return vmax
	return v0 + (vmax - v0) * ((t - t1) / (t2 - t1))


func distance_at(t: float) -> float:
	if t <= 0.0:
		return 0.0
	var s := _spec()
	var v0: float = s["v0"]
	var t1: float = s["t1"]
	var t2: float = s["t2"]
	var vmax: float = s["vmax"]
	if t <= t1:
		return v0 * t
	var ramp_len := t2 - t1
	var d1 := v0 * t1
	if t <= t2:
		var dt := t - t1
		return d1 + v0 * dt + 0.5 * (vmax - v0) * dt * dt / ramp_len
	var d2 := d1 + v0 * ramp_len + 0.5 * (vmax - v0) * ramp_len
	return d2 + vmax * (t - t2)


func spin() -> bool:
	if not frozen or cells.is_empty() or state != "idle":
		return false
	state = "spinning"
	elapsed = 0.0
	position = initial_phase
	speed = speed_at(0.0)
	stopped_index = -1
	chosen = {}
	return true


func advance(dt: float) -> bool:
	if dt <= 0.0:
		return false
	match state:
		"spinning":
			elapsed += dt
			position = initial_phase + distance_at(elapsed)
			speed = speed_at(elapsed)
			return true
		"absorbing":
			_absorb_t = minf(ABSORB_SECONDS, _absorb_t + dt)
			var u := _absorb_t / ABSORB_SECONDS if ABSORB_SECONDS > 0.0 else 1.0
			var eased := 1.0 - (1.0 - u) * (1.0 - u)
			position = _absorb_from + (_absorb_target - _absorb_from) * eased
			speed = 0.0
			if u >= 1.0:
				position = _absorb_target
				state = "stopped"
			return true
	return false


func can_stop() -> bool:
	if state != "spinning":
		return false
	return elapsed >= LOCK_SECONDS and (position - initial_phase) >= LOCK_MIN_CELLS


func stop() -> Dictionary:
	if not can_stop():
		return {}
	var n := cells.size()
	stopped_index = floori(fposmod(position, float(n)) + 0.5) % n
	chosen = (cells[stopped_index] as Dictionary).duplicate(true)
	stop_speed = speed
	_absorb_t = 0.0
	_absorb_from = position
	var delta := fposmod(float(stopped_index) - fposmod(position, float(n)), float(n))
	if delta > float(n) * 0.5:
		delta -= float(n)
	_absorb_target = position + delta
	state = "absorbing"
	speed = 0.0
	return chosen.duplicate(true)


# 单合法结果直接锁定（不空转；由确认卡或自动跳过路径调用）。
func lock_single() -> Dictionary:
	if cells.is_empty() or state != "idle":
		return {}
	stopped_index = 0
	chosen = (cells[0] as Dictionary).duplicate(true)
	position = initial_phase + float(stopped_index)
	elapsed = 0.0
	speed = 0.0
	state = "stopped"
	return chosen.duplicate(true)


func center_index() -> int:
	if cells.is_empty():
		return -1
	return floori(fposmod(position, float(cells.size())) + 0.5) % cells.size()


func is_settled() -> bool:
	return state == "stopped"


func to_dict() -> Dictionary:
	return {
		"route_kind": route_kind,
		"cells": cells.duplicate(true),
		"initial_phase": initial_phase,
		"position": position,
		"elapsed": elapsed,
		"speed": speed,
		"stop_speed": stop_speed,
		"state": state,
		"stopped_index": stopped_index,
		"chosen": chosen.duplicate(true),
		"frozen": frozen,
		"preset": preset,
	}


# 读档契约：已停轮锁定 → 直接恢复 stopped_index/chosen；未停（idle/spinning）→ 回同一冻结条带待机态。
func restore(d: Dictionary) -> void:
	if d.is_empty():
		return
	route_kind = String(d.get("route_kind", route_kind))
	cells = d.get("cells", []).duplicate(true) if d.get("cells", []) is Array else []
	initial_phase = float(d.get("initial_phase", 0.0))
	preset = String(d.get("preset", "control"))
	frozen = bool(d.get("frozen", true))
	_absorb_t = 0.0
	_absorb_from = 0.0
	_absorb_target = 0.0
	var si := int(d.get("stopped_index", -1))
	var ch = d.get("chosen", {})
	if si >= 0 and si < cells.size() and ch is Dictionary and not (ch as Dictionary).is_empty():
		stopped_index = si
		chosen = (ch as Dictionary).duplicate(true)
		var saved_pos := float(d.get("position", initial_phase + float(si)))
		position = saved_pos
		state = "stopped"
		elapsed = float(d.get("elapsed", 0.0))
		speed = 0.0
	else:
		state = "idle"
		position = initial_phase
		elapsed = 0.0
		speed = 0.0
		stopped_index = -1
		chosen = {}


# ---------------------------------------------------------------------------
# 条带构造（Fisher-Yates 洗入参 rng；相邻约束为确定性交换，不再消费 RNG）
# ---------------------------------------------------------------------------

static func build_enemy_cells(rooms: Array, weights: Dictionary, rng: RandomNumberGenerator) -> Array:
	var sorted_rooms: Array = rooms.duplicate()
	sorted_rooms.sort_custom(func(a, b): return String(a.resource_path) < String(b.resource_path))
	var out: Array = []
	var cid := 0
	for r in sorted_rooms:
		var room := r as RoomData
		if room == null:
			continue
		var w := int(weights.get(String(room.duty), 0))
		if w <= 0:
			continue
		var art_path := ""
		if room.art != null:
			art_path = String(room.art.resource_path)
		for k in w:
			out.append({
				"cell_id": "ec%d" % cid,
				"kind": "enemy",
				"room_path": String(room.resource_path),
				"special_kind": "",
				"title": String(room.name),
				"art_path": art_path,
			})
			cid += 1
	_shuffle_fy(out, rng)
	_enforce_max_run(out, "room_path")
	return out


static func build_special_cells(kinds: Array, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var titles := {"shop": "购买补给", "event": "未知遭遇", "chest": "一件未知物品"}
	var icons := {
		"shop": "res://assets/icons/16/board_shop.png",
		"event": "res://assets/icons/16/board_shrine.png",
		"chest": "res://assets/icons/16/board_treasure.png",
	}
	if kinds.size() == 1:
		var sk := String(kinds[0])
		out.append({"cell_id": "sc0", "kind": "special", "room_path": "",
			"special_kind": sk, "title": String(titles.get(sk, sk)), "art_path": String(icons.get(sk, ""))})
		return out
	var cid := 0
	for sk_v in kinds:
		var sk2 := String(sk_v)
		for copy_i in 3:
			out.append({"cell_id": "sc%d" % cid, "kind": "special", "room_path": "",
				"special_kind": sk2, "title": String(titles.get(sk2, sk2)),
				"art_path": String(icons.get(sk2, ""))})
			cid += 1
	_shuffle_fy(out, rng)
	_enforce_max_run(out, "special_kind")
	return out


static func _shuffle_fy(arr: Array, rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i) if rng != null else 0
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


static func _enforce_max_run(arr: Array, key: String) -> void:
	var n := arr.size()
	if n < 3:
		return
	# 严格递减的非负整数 excess（所有环形超 2 连长段的多余格数之和）作为收敛度量；
	# 交换候选覆盖全带 0..n-1；整轮无任何严格递减交换（如数学上不可行分布）安全退出。
	var cur_excess := _ring_excess(arr, key)
	var guard := 0
	var max_guard := n * n * 4
	while cur_excess > 0 and guard < max_guard:
		guard += 1
		var progressed := false
		for i in n:
			if _ring_run_len_containing(arr, key, i) <= 2:
				continue
			var ki := String((arr[i] as Dictionary).get(key, ""))
			for j in n:
				if j == i or String((arr[j] as Dictionary).get(key, "")) == ki:
					continue
				var cand: Variant = arr[i]
				arr[i] = arr[j]
				arr[j] = cand
				var next_excess := _ring_excess(arr, key)
				if next_excess < cur_excess:
					cur_excess = next_excess
					progressed = true
					break
				cand = arr[i]
				arr[i] = arr[j]
				arr[j] = cand
			if progressed:
				break
		if not progressed:
			break


static func _ring_excess(arr: Array, key: String) -> int:
	var n := arr.size()
	if n == 0:
		return 0
	# 找一个与前格不同键的位置作为线性切点（全同键时整圈为一个长度为 n 的环段）。
	var cut := -1
	for p in n:
		if String((arr[p] as Dictionary).get(key, "")) != String((arr[posmod(p - 1, n)] as Dictionary).get(key, "")):
			cut = p
			break
	if cut < 0:
		return maxi(0, n - 2)
	var total := 0
	var run_len := 0
	var prev := ""
	for s_i in n:
		var v := String((arr[posmod(cut + s_i, n)] as Dictionary).get(key, ""))
		if s_i > 0 and v == prev:
			run_len += 1
		else:
			total += maxi(0, run_len - 2)
			run_len = 1
		prev = v
	total += maxi(0, run_len - 2)
	return total


static func _ring_run_len_containing(arr: Array, key: String, pos: int) -> int:
	var n := arr.size()
	if n == 0 or pos < 0 or pos >= n:
		return 0
	var kv := String((arr[pos] as Dictionary).get(key, ""))
	var total := 1
	for s_i in range(1, n):
		if String((arr[posmod(pos - s_i, n)] as Dictionary).get(key, "")) == kv:
			total += 1
		else:
			break
	for s_i2 in range(1, n):
		if String((arr[posmod(pos + s_i2, n)] as Dictionary).get(key, "")) == kv:
			total += 1
		else:
			break
	return mini(total, n)
