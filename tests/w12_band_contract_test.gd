extends Node

# ============================================================================
# W13 · 落带 / 例外契约（2026-12-12 平档 ria 目标带重定，替换 W13 旧带）
#
# 运行：
#   Godot --headless --fixed-fps 60 --path <项目> res://tests/w12_band_contract_test.tscn
#
# 口径（2026-12-12 A/C 组）：
#   · ria 已改为按幕×类型平档（普通 2 / 精英 4 / BOSS 5 / 最终 6），旧 duty 房位斜率作废；
#   · 旧目标带随之重定：每「幕 × 类型」一带，宽度 ≤3 回合，ACT1<ACT2<ACT3 中位严格递增；
#   · 落带 = 中位在带内 且 ±1 覆盖达标；BOSS 仍放宽为 ≥50%，普通/精英 ≥80%；
#   · 分类：57 达标 + 2 机制型例外（毒针群蝠已落带保留登记、勇者的阴影最终 BOSS）
#     + 1 数值型离群（裂界游魂，W16-B2 已落倍率仍未落带）+ 1 BOSS 复核（碎裂魔王）= 61。
#   · 真·最终「勇者的阴影」不套 intent_cycle/duty/counter_tags，由 W11b 镜袋接管。
#
# 断言写推导值与身份，不写死 HP 绝对值。
# ============================================================================

const DATA_PATH := "res://tests/data/w13_band_final.json"
const EXC_PATH := "res://tests/data/w13_band_exceptions.json"
const BAND := {
	"normal": {1: [2, 4], 2: [3, 5], 3: [5, 8]},
	"elite": {1: [3, 6], 2: [9, 12], 3: [12, 15]},
	"boss": {1: [7, 10], 2: [14, 16], 3: [17, 20]},
}
const NEAR_CAP := {"normal": 80.0, "elite": 80.0, "boss": 50.0}
const RIA_NORMAL := 2
const RIA_ELITE := 4
const RIA_BOSS := 5
const RIA_FINAL := 6
const DUTY_OK := {
	"normal": ["base", "build", "operation"],
	"elite": ["output", "operation"],
	"boss": ["output", "operation", "base", "build"],
}
const FORBIDDEN := ["chaos", "auto_stop", "double_light"]

var _checks := 0
var _fails := 0


func _ok(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("W12BAND FAIL: " + label)


func _ready() -> void:
	var text := FileAccess.get_file_as_string(DATA_PATH)
	var data = JSON.parse_string(text) if text != "" else null
	_ok(data is Dictionary, "读数表可解析：%s" % DATA_PATH)
	if not (data is Dictionary):
		_finish()
		return
	var exc_text := FileAccess.get_file_as_string(EXC_PATH)
	var exc = JSON.parse_string(exc_text) if exc_text != "" else null
	_ok(exc is Dictionary, "例外清单可解析：%s" % EXC_PATH)
	if not (exc is Dictionary):
		_finish()
		return

	var rows: Array = data.get("rows", [])
	_ok(rows.size() == 61, "读数表恰好 61 只（本次 %d）" % rows.size())
	var seen := {}
	var cats := {}
	for r in rows:
		_check_row(r, exc)
		seen[String(r.get("name", ""))] = true
		var c := String(r.get("class", ""))
		cats[c] = int(cats.get(c, 0)) + 1
	_ok(seen.size() == 61, "怪物名唯一（%d）" % seen.size())
	_ok(int(cats.get("达标", 0)) == 57, "分类·达标 = 57（实测 %d）" % int(cats.get("达标", 0)))
	_ok(int(cats.get("机制型例外", 0)) == 2, "分类·机制型例外 = 2（实测 %d）" % int(cats.get("机制型例外", 0)))
	_ok(int(cats.get("数值型离群", 0)) == 1, "分类·数值型离群 = 1（实测 %d）" % int(cats.get("数值型离群", 0)))
	_ok(int(cats.get("BOSS 复核", 0)) == 1, "分类·BOSS 复核 = 1（实测 %d）" % int(cats.get("BOSS 复核", 0)))
	for name in exc.keys():
		_ok(seen.has(name), "例外清单只含已测怪物：%s" % name)

	_finish()


func _check_row(r: Dictionary, exc: Dictionary) -> void:
	var name := String(r.get("name", ""))
	var kind := String(r.get("kind", ""))
	var act := int(r.get("act", 0))
	var final_boss := name == "勇者的阴影"
	_ok(BAND.has(kind) and BAND[kind].has(act), "%s 档位/幕合法（%s/%d）" % [name, kind, act])
	if not (BAND.has(kind) and BAND[kind].has(act)):
		return
	var band: Array = BAND[kind][act]
	var lo := int(band[0])
	var hi := int(band[1])

	# 数据绑定：有效 HP 必须能由房间数据 × ante 推导出来。
	var room: RoomData = load(String(r.get("path", "")))
	_ok(room != null, "%s 房间资源可加载：%s" % [name, r.get("path", "")])
	if room != null:
		var base := int(room.hp)
		if base <= 0 and room.archetype != null:
			base = int(room.archetype.hp_base)
		_ok(base > 0, "%s 基础 HP > 0（房 hp / 族 hp_base）" % name)
		var ria := RIA_FINAL if final_boss else _ria_for(kind)
		var scale := pow(DuelController.BALANCE.ante_act_step_hp, act - 1) \
			* pow(DuelController.BALANCE.ante_room_step_hp, ria)
		var derived_eff := int(round(float(base) * scale))
		var frozen_eff := int(r.get("hp_eff", -1))
		_ok(absi(derived_eff - frozen_eff) <= 1,
			"%s 有效 HP 推导一致：房/族 %d × %.4f = %d，读数 %d" % [name, base, scale, derived_eff, frozen_eff])

	# 落带：按 W13-A3 口径重算（BOSS ±1 ≥50%，其余 ≥80%）。
	var med := float(r.get("turn_med", -999))
	var near := float(r.get("near_pct", 0.0))
	var cap := float(NEAR_CAP[kind])
	var band_ok := lo <= med and med <= hi and near >= cap
	_ok(band_ok == bool(r.get("band_ok", false)),
		"%s 落带状态一致（中位 %.1f / 带 %d–%d / ±1 %.0f%% ≥ %.0f%%）" % [name, med, lo, hi, near, cap])
	_ok(float(r.get("near_cap_pct", -1.0)) == cap, "%s 冻结判据 cap=%.0f" % [name, cap])

	# 例外：未落带必须登记；已落带只允许「机制可见性」例外保留登记；BOSS 复核单独登记。
	var e: Dictionary = exc.get(name, {})
	var ec := String(e.get("class", ""))
	if not band_ok:
		_ok(String(e.get("reason", "")).strip_edges() != "", "%s 未落带必须登记原因" % name)
		_ok(ec == "机制型例外" or ec == "数值型离群", "%s 未落带分类合法（%s）" % [name, ec])
		_ok(ec == String(r.get("class", "")), "%s 读数分类与例外清单一致" % name)
	elif name == "碎裂魔王":
		_ok(ec == "BOSS 复核", "%s 必须登记 BOSS 复核" % name)
		_ok(String(r.get("class", "")) == "BOSS 复核", "%s 读数分类为 BOSS 复核" % name)
	elif name == "毒针群蝠":
		_ok(ec == "机制型例外", "%s 已落带仍按机制可见性登记" % name)
		_ok(String(r.get("class", "")) == "机制型例外", "%s 读数分类为机制型例外" % name)
	else:
		_ok(not e.has("class"), "%s 已落带但例外清单仍有 class（过期）" % name)

	# 结构：61 只逐只核对（真·最终按 W11b 例外处理）。
	_ok(String(r.get("mechanic_summary", "")).strip_edges() != "", "%s 有机制摘要" % name)
	var blob := " ".join([name, String(r.get("mechanic_summary", ""))])
	for bad in FORBIDDEN:
		_ok(not blob.contains(bad), "%s 无 %s 残留" % [name, bad])
	if final_boss:
		_ok(String(r.get("class", "")) == "机制型例外", "真·最终按 W11b 机制例外登记")
		return
	_ok(not (r.get("intent_cycle", []) as Array).is_empty(), "%s intent_cycle 非空" % name)
	_ok(DUTY_OK[kind].has(String(r.get("duty", ""))), "%s duty 合法（%s）" % [name, String(r.get("duty", ""))])
	_ok((r.get("counter_tags", []) as Array).size() >= 2, "%s counter_tags ≥2" % name)
	_ok(bool(r.get("struct_ok", false)), "%s 静态结构检查通过" % name)


func _ria_for(kind: String) -> int:
	if kind == "normal":
		return RIA_NORMAL
	if kind == "elite":
		return RIA_ELITE
	return RIA_BOSS


func _finish() -> void:
	print("W12BAND|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
