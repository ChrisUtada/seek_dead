extends RefCounted

# ============================================================================
# W4（2026-12-06）· 三连/组合判定单一真源（TripleRule）
#
# 背景：仓库里曾有三套并存的「三连」判定——
#   ① combat_system：按 counts 聚合（族≥3 / 同元素≥3）——**冻结列与锁轮列已被剔除**，只覆盖
#      damage/special 的族三连（heal 另有 heal_triple）；
#   ② shadow_projection_gimmick P3：读停轮后 grid 三列 resource_path 相同（排除 trash/gold）；
#   ③ compulsion_rule_gimmick 律法：读 grid 做「同元素 / 全异 / 全伤害」。
# 本文件提供 ②③ 共用的 grid 口径判定，二者改为调用这里（行为等价重构）。
#
# ⚠ 与 ① 的口径差异**已知且保留**（W4 工单要求「不要自行统一成新口径」）：
#   - ① 统计 counts（frozen_cols / lock_cols 已剔除），grid 口径看不到失效列；
#   - ① 的 acc["triple"] 只由 damage/special 触发，grid 口径「任意符号」都算三连。
#   W4 未改 combat_system 的 counts 口径；差异表见回报文档。
#
# 不注册 class_name（headless 不刷新类缓存），调用方用 preload(...) 取。
# ============================================================================

const TRASH_KINDS := ["trash", "gold"]


# 有效三连：三列资源路径相同且都非空，且都不是 MISS/废铁/金币。
# 与 shadow_projection P3 旧的 inline 判定等价（同路径 ⇒ 同 kind，只判首列 kind 即等价）。
static func is_valid_triple(grid: Array, _grid_elem: Array) -> bool:
	if grid.size() < 3:
		return false
	var path0 := ""
	for r in 3:
		if not (grid[r] is Array) or (grid[r] as Array).is_empty():
			return false
		var sym = grid[r][0]
		if sym == null:
			return false
		var p := String(sym.resource_path)
		if p == "":
			return false
		if String(sym.kind) in TRASH_KINDS:
			return false
		if r == 0:
			path0 = p
		elif p != path0:
			return false
	return true


# 三格同元素（读 grid_elem；含 "none"——废铁三列同元素也算达成，与天平审判官旧口径一致）。
static func same_element(grid_elem: Array) -> bool:
	if grid_elem.size() < 3:
		return false
	for r in 3:
		if not (grid_elem[r] is Array) or (grid_elem[r] as Array).is_empty():
			return false
	var e0 := String(grid_elem[0][0])
	return e0 == String(grid_elem[1][0]) and e0 == String(grid_elem[2][0])


# 三格全异（按 resource_path 比较；同路径的废铁格不算全异）。
static func all_distinct(grid: Array) -> bool:
	if grid.size() < 3:
		return false
	var paths: Array[String] = []
	for r in 3:
		if not (grid[r] is Array) or (grid[r] as Array).is_empty():
			return false
		var sym = grid[r][0]
		if sym == null:
			return false
		paths.append(String(sym.resource_path))
	return paths[0] != paths[1] and paths[0] != paths[2] and paths[1] != paths[2]


# 三格全为攻击符号（damage；special 不算——与天平审判官旧口径一致）。
static func all_damage(grid: Array) -> bool:
	if grid.size() < 3:
		return false
	for r in 3:
		if not (grid[r] is Array) or (grid[r] as Array).is_empty():
			return false
		var sym = grid[r][0]
		if sym == null or String(sym.kind) != "damage":
			return false
	return true
