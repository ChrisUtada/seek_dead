extends BossGimmick

const ICON := "🐚"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 开合相立绘：纯展示层，让玩家一眼看到脆弱窗口；不参与护甲/回血/意图结算。
const ART_CLOSED = preload("res://assets/characters/cocoon_sentinel/closed_hd.png")
const ART_OPEN = preload("res://assets/characters/cocoon_sentinel/open_hd.png")
const ART_SCALE := 3.125

# 幕一 BOSS·茧居石雕「开合节律」（cocoon_cycle · W10 2026-12-07 循环化）：
# 固定循环 A A J H：闭合 3 拍（护甲补满 shell_armor + 回血 heal_per_turn；第 3 拍 J 注废由循环承载）
#   → 开合 1 拍（护甲归零 + 强制重击 open_heavy_mult）。唯一输出窗口 = 开合拍。
# 主动破甲（特殊三连）可把下一次闭合提前缩短 1 拍：破甲后的下一拍提前开合。
# 与铁瓮（永久甲，破甲一次投资永久生效）差异化：本 BOSS 甲每回合补满，正解 = 节奏管理。
# 单侧性纪律：只操作本 BOSS 的 enemy_armor/enemy_hp/enemy_intent（敌人侧），无跨侧共享。

var _cycle_period := 4
var _shell_armor := 45
var _open_armor := 0
var _heal_per_turn := 6
var _open_heavy_mult := 2.0
var _turns := 0
var _is_open := false
var _open_early := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_cycle_period = maxi(2, int(p.get("cycle_period", 4)))
	_shell_armor = int(p.get("shell_armor", 45))
	_open_armor = int(p.get("open_armor", 0))
	_heal_per_turn = int(p.get("heal_per_turn", 6))
	_open_heavy_mult = float(p.get("open_heavy_mult", 2.0))
	_turns = 0
	_is_open = false
	_open_early = false
	# 进房即闭合：厚甲补满
	ctrl.enemy_armor_max = _shell_armor
	ctrl.enemy_armor = _shell_armor
	_show_phase(ctrl, false)
	ctrl.hud._log("🐚 茧壳闭合：厚甲 %d 展开，每 %d 拍探头一次（开合期护甲归零）；主动破甲可提前 1 拍开合" % [_shell_armor, _cycle_period])

func on_turn_begin(ctrl) -> void:
	_turns += 1
	var scheduled_open: bool = (_turns % _cycle_period) == 0
	var is_open: bool = scheduled_open or _open_early
	_is_open = is_open
	_open_early = false
	if is_open:
		# 开合：甲归零 + 不回血 + 强制重击（威慑窗口）——意图直接→直接覆写，玩家提前一回合可见
		ctrl.enemy_armor_max = _open_armor
		ctrl.enemy_armor = _open_armor
		_show_phase(ctrl, true)
		var hv: int = int(round(ctrl.enemy_atk * _open_heavy_mult))
		var sd: IntentData = ctrl.status_system.intent_def("heavy")
		ctrl.enemy_intent = {"data": sd, "type": "heavy", "value": hv}
		ctrl.hud._log("🐚 茧壳裂开！护甲归零，探头重击 %d（脆弱窗口！）" % hv)
		ctrl.hud._refresh_meta()
		return
	# 闭合：甲每回合补满（周期重置甲——闭合期破甲只管当回合）+ 休养回血
	ctrl.enemy_armor_max = _shell_armor
	ctrl.enemy_armor = _shell_armor
	_show_phase(ctrl, false)
	if _heal_per_turn > 0 and ctrl.enemy_hp > 0 and ctrl.enemy_hp < ctrl.enemy_hp_max:
		var before: int = int(ctrl.enemy_hp)
		ctrl.enemy_hp = mini(ctrl.enemy_hp + _heal_per_turn, ctrl.enemy_hp_max)
		var gained: int = int(ctrl.enemy_hp) - before
		ctrl.hud._log("🐚 茧壳内休养 +%d（HP %d/%d）" % [gained, int(ctrl.enemy_hp), int(ctrl.enemy_hp_max)])
		if gained > 0:
			ctrl.hud._popup("🐚+%d" % gained, Palette.POP_HEAL, ctrl.hud._enemy_sprite_anchor())


# W11b F3：投影单拍固定为「闭合」——重置开合计数与提前开合标记，保证本次必定补甲（残血则回血）。
func prime_for_projection(_ctrl) -> void:
	_turns = 0
	_is_open = false
	_open_early = false


# 主动破甲（特殊三连）：闭合期缩短 1 拍——下一拍提前开合。
func on_armor_break(ctrl) -> void:
	if _is_open:
		return
	_open_early = true
	ctrl.hud._log("🐚 茧壳破口：主动破甲成功——闭合期缩短 1 拍，下一拍提前开合")

# 相变立绘：只改敌方 TextureRect，不触碰护甲、回血、意图或 RNG。
func _show_phase(ctrl, is_open: bool) -> void:
	if ctrl.hud != null:
		ctrl.hud.set_enemy_art(ART_OPEN if is_open else ART_CLOSED, ART_SCALE)


# Step 5：开合回合 = 玩家输出窗口（护甲归零、不回血），但敌人会强制重击。
func recovery_window(_ctrl) -> bool:
	return _is_open


func rhythm_window(_ctrl) -> String:
	return "恢复" if _is_open else ""


func recovery_title(_ctrl) -> String:
	return "茧壳开合"


func recovery_detail(_ctrl) -> String:
	return "护甲归零、不再回血；本回合可抢输出，也可先防御这次强制重击。"
