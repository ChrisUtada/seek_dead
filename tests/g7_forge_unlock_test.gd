extends Node

# ============================================================================
# G7-1 铸式解锁改行为条件测试（2026-11-20）
# 方案 §10.1 / G7-1：解锁从"历史 R2"改为"行为条件（累计出场 N 局）"，保留老存档解锁。
# ============================================================================

var _fails := 0
var _checks := 0
const FIRE := "res://resources/weapon_templates/fire_sword.tres"


func _ok(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("G7-1 FAIL: " + label)


func _ready() -> void:
	await get_tree().process_frame
	var duel: DuelController = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	var fs = duel._forge_styles

	# Sprint 2B：铸式解锁与设置整体退役——出场/历史 R2 都不再解锁铸式；老档字段原样保留。
	duel.meta["codex"] = {}
	duel._codex = preload("res://scripts/systems/codex_system.gd").new(duel)
	_ok(not fs.unlocked(FIRE) and not fs.is_supported(FIRE), "下线后初始不支持/未解锁")
	for i in range(3):
		duel._codex.note_style_use(FIRE)
	_ok(duel._codex.style_uses_of(FIRE) == 3, "codex 出场统计本身仍兼容（3）")
	_ok(not fs.unlocked(FIRE), "累计出场 3 局后铸式仍不解锁（已下线）")
	_ok(not fs.unlock_text(FIRE).contains("出场"), "铸式解锁文案不再误导玩家刷出场（%s）" % fs.unlock_text(FIRE))

	duel.meta["codex"] = {FIRE: {"best_rank": 2, "best_mastery": 7, "style_uses": 0}}
	duel._codex = preload("res://scripts/systems/codex_system.gd").new(duel)
	_ok(not fs.unlocked(FIRE), "老存档历史 R2 不再解锁铸式")

	_ok(not fs.set_style(FIRE, "lie_ren") and not fs.set_style(FIRE, ""),
		"set_style 对变体与标准形态均返回 false")

	duel.meta["forge_styles"] = {FIRE: "lie_ren", "other_legacy": "keep_me"}
	var before_other: Dictionary = duel.meta.get("forge_styles", {}).duplicate(true)
	_ok(not fs.set_style(FIRE, "lie_ren"), "再次 set_style 拒绝")
	_ok(duel.meta["forge_styles"] == before_other and String(fs.selected_id(FIRE)) == "" \
			and fs.power_bonus(FIRE) == 0 and fs.pierce_at(FIRE) == 3,
		"老档 forge_styles 不被篡改且运行时修正恒 0（保留 %s）" % str(duel.meta["forge_styles"]))
	_ok(not fs.unlocked("res://resources/weapon_templates/nope.tres"), "不存在的武器同样不生效")

	print("G7-1 FORGE UNLOCK RESULT: %d checks, %d fails" % [_checks, _fails])
	print("G7FORGE|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
