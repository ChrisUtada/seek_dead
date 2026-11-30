class_name OnboardingAssist
extends RefCounted

# ============================================================================
# G7-5 辅助选项快照（2026-11-20）
# 2026-12-01：删除全部攻略式提示（首局四件事与 circuit/forge_style/signature
# contextual 文案）——用户裁定 ACT1 不通过文字讲解机制。
# 本文件只保留「辅助来源标注」与遥测快照，与战斗提示无关。
# ============================================================================

var _ctrl


func _init(ctrl) -> void:
	_ctrl = ctrl


# ---- 辅助选项来源标注（§11.3：与奖励遥测分开）----

# 当前速度/预览设置的来源：assist（玩家主动辅助选项）/ reward（奖励卡）/ default
func assist_source() -> String:
	var rd = _ctrl.readability
	if rd == null:
		return "none"
	# 奖励卡 slow_ramp 走 reel_controls；辅助预设走 readability.preset
	var from_reward: bool = _ctrl.reel_controls.has("slow_ramp") if (_ctrl.reel_controls is Dictionary) else false
	if from_reward and String(rd.preset) == "control":
		return "reward"
	if String(rd.preset) == "readable":
		return "assist"
	return "default"


# 供遥测记录的辅助快照（与 reward_choices 等奖励数据分离）
func assist_snapshot() -> Dictionary:
	var rd = _ctrl.readability
	return {
		"source": assist_source(),
		"preset": String(rd.preset) if rd != null else "",
		"preview_slots": int(rd.preview_slots) if rd != null else 0,
	}
