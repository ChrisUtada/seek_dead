extends Node

# ============================================================================
# BOSS 主题池契约（2026-12-02）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/boss_theme_pool_contract_test.tscn
#
# 覆盖：
#   A 所有配置了 boss_reward_weapons 的房间，池中每把武器都可加载且 archived != true
#   B 每个 BOSS 的主题池里至少有一把「相克元素」武器：
#       light→dark / dark→light / ice→fire / fire→ice / poison→light
#     相克表是硬编码的人工期望，不得用实际池反推；BOSS 元素不在表里直接 FAIL，
#     不允许「填不出来就跳过」。
#   C 每个 BOSS 主题池的 uncommon / rare / epic 三档全部有候选（2026-12-02 第二修）：
#      降档对象改为火/冰冗余 epic 后，暗/毒各保留唯一 epic，12 个池恢复三档。
#
# 这两条把 2026-12-02 的修复钉死：9 个 BOSS 的 uncommon 缺口曾全部指向归档武器，
# 主题池整档消失。今后任何归档件回流主题池、或主题池丢掉相克元素都会在这里变红。
# ============================================================================

const ROOM_DIR := "res://resources/rooms/"
const ROOM_COUNT := 12   # 非最终 BOSS 且配置了主题池的房间数

const COUNTER := {
	"light": "dark",
	"dark": "light",
	"ice": "fire",
	"fire": "ice",
	"poison": "light",
}

const BOSS_TIERS := ["uncommon", "rare", "epic"]

var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	_run()
	print("BOSSTHEME|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _run() -> void:
	var rooms := _boss_rooms()
	_check(rooms.size() == ROOM_COUNT,
		"配置 boss_reward_weapons 的 BOSS 房 %d 个（实测 %d）" % [ROOM_COUNT, rooms.size()])
	for room in rooms:
		_audit_room(room)


func _boss_rooms() -> Array:
	var out: Array = []
	for p in ResourceScan.scan_paths(ROOM_DIR):
		var room = load(String(p))
		if room == null or not (room is RoomData):
			continue
		if (room.boss_reward_weapons as Array).is_empty():
			continue
		out.append(room)
	return out


func _audit_room(room) -> void:
	var key := String(room.resource_path).get_file().get_basename()
	var archived: Array[String] = []
	var elems: Array[String] = []
	var tier_count := {"uncommon": 0, "rare": 0, "epic": 0}
	for p in room.boss_reward_weapons:
		var path := String(p)
		var w = load(path)
		if w == null:
			_check(false, "%s 主题武器可加载：%s" % [key, path])
			continue
		if bool(w.get("archived")):
			archived.append(path.get_file().get_basename())
		elems.append(String(w.get("element")))
		var rq := String(w.get("rarity"))
		if tier_count.has(rq):
			tier_count[rq] += 1
	_check(archived.is_empty(),
		"%s 主题池不含归档武器（归档 %s）" % [key, str(archived)])

	var missing: Array[String] = []
	for tier in BOSS_TIERS:
		if int(tier_count[tier]) == 0:
			missing.append(tier)
	_check(missing.is_empty(),
		"%s 主题池三档齐备 uncommon/rare/epic（缺 %s；实测 %s）" % [
			key, str(missing), str(tier_count)])

	var boss_elem := String(room.element)
	var want := String(COUNTER.get(boss_elem, ""))
	if want == "":
		_check(false, "%s BOSS 元素 %s 未登记相克表，不得放行" % [key, boss_elem])
		return
	_check(elems.has(want),
		"%s [%s] 主题池含相克元素 %s 武器（池元素 %s）" % [
			key, boss_elem, want, str(elems)])


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + what)
	else:
		_fails += 1
		print("FAIL  " + what)
