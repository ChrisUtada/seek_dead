extends Node

# ============================================================================
# G7-5 辅助选项测试（2026-11-20；2026-12-01 更新）
# 2026-12-01：用户裁定删除全部攻略式提示（首局四件事与 contextual 文案）。
# 本测试只保留 §11.3 的「辅助来源与奖励遥测分开记录」，并反证提示接口已移除。
# ============================================================================

var _fails := 0
var _checks := 0


func _ok(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("G7-5 FAIL: " + label)


func _ready() -> void:
	await get_tree().process_frame
	var duel: DuelController = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	var ob = duel.onboarding
	_ok(ob != null, "OnboardingAssist 已注入")

	# ① 提示接口已整体移除（2026-12-01 用户裁定：ACT1 不用文字讲机制）
	_ok(not ob.has_method("hint"), "hint() 已移除")
	_ok(not ob.has_method("is_shown"), "is_shown() 已移除")
	_ok(not ob.has_method("all_done"), "all_done() 已移除")
	_ok(duel.meta.get("onboarding", null) == null, "不再写入 onboarding 引导进度")

	# ② 辅助来源标注：默认
	duel.reel_controls.clear()
	duel.readability.apply_preset("control")
	_ok(ob.assist_source() == "default", "默认来源 default（%s）" % ob.assist_source())

	# ③ 辅助来源：assist（readable 预设）
	duel.readability.apply_preset("readable")
	_ok(ob.assist_source() == "assist", "辅助预设来源 assist（%s）" % ob.assist_source())
	var snap: Dictionary = ob.assist_snapshot()
	_ok(snap.get("source") == "assist" and snap.has("preset"), "辅助快照结构正确")

	# ④ 辅助来源：reward（slow_ramp 奖励卡 + control 预设）
	duel.readability.apply_preset("control")
	duel.reel_controls["slow_ramp"] = true
	_ok(ob.assist_source() == "reward", "奖励卡来源 reward（%s）" % ob.assist_source())

	# ⑤ 遥测 assist 字段（与奖励数据分开）
	duel._telemetry.assist_snapshot = ob.assist_snapshot()
	var t2: Dictionary = duel._telemetry.summary()
	_ok((t2["assist"] as Dictionary).has("source"), "遥测 assist 含来源")

	print("G7-5 ONBOARDING RESULT: %d checks, %d fails" % [_checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
