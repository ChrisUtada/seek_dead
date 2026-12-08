extends Node

# ============================================================================
# W12 阶段二 · 落带 / 承伤 / 续航 契约（2026-12-08）
#
# 运行：
#   Godot --headless --fixed-fps 60 --path <项目> res://tests/w12_band_contract_test.tscn
#
# 口径：
#   · 目标带按幕拆分（ACT1 2–3 / 3–5 / 7–10；ACT2 4–5 / 8–10 / 14–16；
#     ACT3 6–7 / 12–14 / 17–19），落带 = 中位在带内且 ≥80% 场次落在带 ±1；
#   · 承伤 = 单场累计承伤 / 100 玩家最大 HP；普通 25% / 精英 50% / BOSS 70%；
#   · 续航 = 连续两场（种子两两成对）后 >30% HP。
#
# 断言（写推导值，不写死 HP 绝对值）：
#   1. 读数表 61 项齐全，房间路径可加载；
#   2. 由 RoomData.hp（或族基准）× BALANCE ante 倍率推导的「有效 HP」与读数表一致（±1）；
#   3. 读数表里的落带/承伤/续航状态与按口径重算的结果一致；
#   4. 任何未达标项必须在 exceptions JSON 中登记非空原因；达标项不得残留过期例外。
# ============================================================================

const DATA_PATH := "res://tests/data/w12_band_final.json"
const EXC_PATH := "res://tests/data/w12_band_exceptions.json"
const BAND := {
	"normal": {1: [2, 3], 2: [4, 5], 3: [6, 7]},
	"elite": {1: [3, 5], 2: [8, 10], 3: [12, 14]},
	"boss": {1: [7, 10], 2: [14, 16], 3: [17, 19]},
}
const DMG_CAP := {"normal": 25.0, "elite": 50.0, "boss": 70.0}
const SUSTAIN_MIN := 30.0
const SUSTAIN_RATE_MIN := 80.0
const NEAR_RATE_MIN := 80.0
const RIA_NORMAL := {"base": 0, "build": 1, "operation": 3}
const RIA_ELITE := {"output": 2, "operation": 4}
const RIA_BOSS := 5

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
	for r in rows:
		_check_row(r, exc)
		seen[String(r.get("name", ""))] = true
	_ok(seen.size() == 61, "怪物名唯一（%d）" % seen.size())
	for name in exc.keys():
		_ok(seen.has(name), "例外清单只含已测怪物：%s" % name)

	_finish()


func _check_row(r: Dictionary, exc: Dictionary) -> void:
	var name := String(r.get("name", ""))
	var kind := String(r.get("kind", ""))
	var act := int(r.get("act", 0))
	_ok(BAND.has(kind) and BAND[kind].has(act), "%s 档位/幕合法（%s/%d）" % [name, kind, act])
	if not (BAND.has(kind) and BAND[kind].has(act)):
		return
	var band: Array = BAND[kind][act]
	var lo := int(band[0])
	var hi := int(band[1])

	# 数据绑定：有效 HP 必须能由房间数据 × ante 推导出来（不写死 HP 绝对值）。
	var room: RoomData = load(String(r.get("path", "")))
	_ok(room != null, "%s 房间资源可加载：%s" % [name, r.get("path", "")])
	if room == null:
		return
	var base := int(room.hp)
	if base <= 0 and room.archetype != null:
		base = int(room.archetype.hp_base)
	_ok(base > 0, "%s 基础 HP > 0（房 hp / 族 hp_base）" % name)
	var ria := _ria_for(kind, String(r.get("duty", "")))
	var scale := pow(DuelController.BALANCE.ante_act_step_hp, act - 1) \
		* pow(DuelController.BALANCE.ante_room_step_hp, ria)
	var derived_eff := int(round(float(base) * scale))
	var frozen_eff := int(r.get("hp_eff", -1))
	_ok(absi(derived_eff - frozen_eff) <= 1,
		"%s 有效 HP 推导一致：房/族 %d × %.4f = %d，读数 %d" % [name, base, scale, derived_eff, frozen_eff])

	# 落带：口径重算 vs 冻结读数。
	var med := float(r.get("turn_med", -999))
	var near := float(r.get("near_pct", 0.0))
	var band_ok := lo <= med and med <= hi and near >= NEAR_RATE_MIN
	_ok(band_ok == bool(r.get("band_ok", false)),
		"%s 落带状态一致（中位 %.1f / 带 %d–%d / ±1 %.0f%%）" % [name, med, lo, hi, near])

	# 承伤：单场累计 / 100。
	var dmg_pct := float(r.get("dmg_pct", 999.0))
	var dmg_ok := dmg_pct <= float(DMG_CAP[kind])
	_ok(dmg_ok == bool(r.get("dmg_ok", false)),
		"%s 承伤状态一致（%.0f%% ≤ %.0f%%）" % [name, dmg_pct, DMG_CAP[kind]])

	# 续航：连续两场后 >30%。
	var sust := float(r.get("sustain_pct", 0.0))
	var sust_ok := sust >= SUSTAIN_RATE_MIN
	_ok(sust_ok == bool(r.get("sustain_ok", false)),
		"%s 续航状态一致（%.0f%% ≥ %.0f%%）" % [name, sust, SUSTAIN_RATE_MIN])

	# 例外清单：未达标必须登记非空原因；达标不得残留过期例外。
	var e: Dictionary = exc.get(name, {})
	if not band_ok:
		_ok(String(e.get("turn", "")).strip_edges() != "", "%s 未落带必须登记原因" % name)
	elif e.has("turn"):
		_ok(false, "%s 已落带但例外清单仍有 turn（过期）" % name)
	if not dmg_ok:
		_ok(String(e.get("damage", "")).strip_edges() != "", "%s 承伤超带必须登记原因" % name)
	elif e.has("damage"):
		_ok(false, "%s 承伤达标但例外清单仍有 damage（过期）" % name)
	if not sust_ok:
		_ok(String(e.get("sustain", "")).strip_edges() != "", "%s 续航不达标必须登记原因" % name)
	elif e.has("sustain"):
		_ok(false, "%s 续航达标但例外清单仍有 sustain（过期）" % name)


func _ria_for(kind: String, duty: String) -> int:
	if kind == "normal":
		return int(RIA_NORMAL.get(duty, 0))
	if kind == "elite":
		return int(RIA_ELITE.get(duty, 2))
	return RIA_BOSS


func _finish() -> void:
	print("W12BAND|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
