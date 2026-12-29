extends RefCounted

# Sprint 2B：局外横向铸式已退役下线，保留脚本与公共方法签名作为只读/空值兼容壳。
# 老档 meta["forge_styles"] 原样保留（不清洗、不回写其它键），所有运行时修正恒为 0 / 默认值。

var _ctrl

const META_KEY := "forge_styles"
const UNLOCK_USES := 3
const LEGACY_UNLOCK_RANK := 2
const FILE_PREFIX := "res://resources/weapon_templates/"
const SYM_PREFIX := "res://resources/symbols/"
const STYLES := {}


func _init(ctrl) -> void:
	_ctrl = ctrl
	_ensure_meta()


# 只保证字段是 Dictionary；老档已有内容原样保留，不清洗、不丢键、不写其它 meta 键。
func _ensure_meta() -> void:
	if _ctrl == null:
		return
	if not (_ctrl.meta.get(META_KEY) is Dictionary):
		_ctrl.meta[META_KEY] = {}


func is_supported(_path: String) -> bool:
	return false


func style_def(_path: String) -> Dictionary:
	return {}


func selected_def(_path: String) -> Dictionary:
	return {}


func selected_id(_path: String) -> String:
	return ""


func set_style(_path: String, _id: String) -> bool:
	return false


func current_rank(_path: String) -> int:
	return 1


func unlocked(_path: String) -> bool:
	return false


func unlock_text(_path: String) -> String:
	return "已下线（由 R3 武器觉醒取代）"


func power_bonus(_path: String) -> int:
	return 0


func hit_delta(_path: String) -> float:
	return 0.0


func weight_delta(_path: String, _sym_path: String) -> float:
	return 0.0


func pierce_at(_path: String) -> int:
	return 3


func status_bonus(_path: String) -> int:
	return 0


func preview_map() -> Dictionary:
	return {}


func describe(_path: String) -> String:
	return ""


func strip_diff(_path: String) -> Array:
	return []


func stat_line(_path: String) -> String:
	return ""


func supported_paths() -> Array:
	return []
