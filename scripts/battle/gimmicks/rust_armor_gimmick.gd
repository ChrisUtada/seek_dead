extends BossGimmick

const ICON := "🛡❄"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 两形态立绘（纯展示层）：P1 熔铸护甲 = 房间默认 art（boss_96_hd）；P2 深冻·寒霜加重（<50%）= deepfreeze_hd。
const ART_DEEPFREEZE = preload("res://assets/characters/frozen_urn/deepfreeze_hd.png")
const ART_SCALE := 3.125

# 幕一 BOSS·冰封铁瓮「熔铸护甲」（W10 2026-12-07 循环化）：
# 护甲为扁平池（先破甲后掉血，见 DuelController._apply_enemy_damage）；
# 固定循环 A A H；每个 3 拍组的第 1 拍 = 加压拍：+per_stack 护甲 + 冻结 1 列（player_frost）。
# P2<phase2_hp_ratio（默认 50%）：加压拍冻结提升为 2 列，并在**前一拍公开预告**（不掷骰，确定性）。
# 破甲（特殊三连清空护甲）：立即解冻，并取消下一次 H 拍的强化攻击（降级为普通攻击）。
# 叠甲/冻结封顶后不再加压；每 interval 拍重复，不消耗 RNG。
# T24 参数化：interval/per_stack/max_stacks/first_pressure_turn/phase2_hp_ratio 读 RoomData.gimmick_params。

var _interval := 2
var _per_stack := 8
var _max_stacks := 3
var _first_pressure_turn := 2
var _phase2_hp_ratio := 0.5
# Step 4（锈铁傀儡）：叠甲/冻结同回合附加腐蚀（护盾收益 -25%，破甲或清净解除）。
var _apply_corrode := false

var _stacks := 0
var _turns := 0
var _last_pressure_turn := -1
var _phase2 := false
var _warned_two_cols := false
var _cancel_empower := false

func on_room_start(ctrl) -> void:
	_stacks = 0
	_turns = 0
	_last_pressure_turn = -1
	_phase2 = false
	_warned_two_cols = false
	_cancel_empower = false
	var room: RoomData = ctrl.current_room
	var p: Dictionary = room.gimmick_params if room != null else {}
	_interval = maxi(1, int(p.get("interval", 2)))
	_per_stack = int(p.get("per_stack", 8))
	_max_stacks = int(p.get("max_stacks", 3))
	_first_pressure_turn = maxi(1, int(p.get("first_pressure_turn", 2)))
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.5))
	_apply_corrode = bool(p.get("apply_corrode", false))
	ctrl.hud._log("🛡 熔铸护甲展开：每 %d 拍第 1 拍叠甲 +%d 并冻结，最多 %d 层" % [_interval, _per_stack, _max_stacks])
	ctrl.hud._log("🛡 熔铸节律：加压拍（叠甲+冻结）→ 恢复间隙；HP<%d%% 时冻结升级为 2 列且提前 1 拍预告" % int(_phase2_hp_ratio * 100))

func on_turn_begin(ctrl) -> void:
	_turns += 1
	# P2 预告：下一拍是加压拍时，提前公开「2 列冻结」。
	_warned_two_cols = false
	if _phase2 and _is_pressure_turn(_turns + 1):
		_warned_two_cols = true
		ctrl.hud._log("❄ 寒潮预警：下一拍熔铸加压强化——冻结 2 列（提前 1 拍公开）")
	if _is_pressure_turn(_turns):
		_last_pressure_turn = _turns
		if _stacks < _max_stacks:
			_stacks += 1
			ctrl.enemy_armor_max += _per_stack
			ctrl.enemy_armor += _per_stack
			ctrl.hud._log("⚠ 熔铸爆发：护甲 +%d（%d/%d 层，护甲 %d/%d）" % [
				_per_stack, _stacks, _max_stacks, int(ctrl.enemy_armor), int(ctrl.enemy_armor_max)])
			# 冻结列数确定性：P2 = 2 列，P1 = 1 列；上限读 frozen StatusDef.max_cols。
			var frozen_def: StatusDef = ctrl.status_system.status_def("frozen")
			var fc_max: int = int(frozen_def.max_cols) if frozen_def != null else 2
			var want: int = 2 if _phase2 else 1
			var cols: int = clampi(want, 1, maxi(1, fc_max))
			ctrl.player_frost = cols
			ctrl.hud._log("❄ 寒霜侵蚀：冻结 %d 列（次回合自消，清净药剂可当回合解除）" % cols)
			if _apply_corrode:
				ctrl.apply_debuff("corrode")
				ctrl.hud._log("🧪 锈蚀：护盾收益 -25%（破甲或清净解除）")
		else:
			ctrl.hud._log("🛡 熔铸已封顶：本拍不再叠甲/冻结")
	# 破甲取消下一次强化攻击：H 拍降级为普通攻击（直接→直接覆写，调度器白名单允许）。
	if _cancel_empower and String(ctrl.enemy_intent.get("type", "")) == "heavy":
		_cancel_empower = false
		var att: IntentData = ctrl.status_system.intent_def("attack")
		ctrl.enemy_intent = {"data": att, "type": "attack", "value": int(ctrl.enemy_atk)}
		ctrl.hud._log("🛡→⚔ 熔铸开裂：强化重击被取消，本拍降级为普通攻击")
	if recovery_window(ctrl):
		ctrl.hud._log("⚔ 熔铸间隙：本回合不再叠甲/冻结，抓住破甲与输出窗口")

func _is_pressure_turn(n: int) -> bool:
	if n < _first_pressure_turn:
		return false
	return (n - _first_pressure_turn) % _interval == 0

func recovery_window(_ctrl) -> bool:
	return _last_pressure_turn >= 0 and _turns == _last_pressure_turn + 1


func recovery_title(_ctrl) -> String:
	return "熔铸间隙"


func recovery_detail(_ctrl) -> String:
	return "本回合不新增叠甲/冻结；可争取三连、破甲或集中输出。"


# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	if _phase2 or _phase2_hp_ratio <= 0.0:
		return
	if ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		ctrl.hud._log("❄ 寒潮升级：HP<%d%%——后续加压拍冻结 2 列，且提前 1 拍预告" % int(_phase2_hp_ratio * 100))
		ctrl.hud._popup("❄ 寒潮升级！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		_show_art(ctrl, ART_DEEPFREEZE)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


# W11b F3：投影实例复用——按次预热到加压拍，并清空叠层上限，保证本次应用必出「叠甲 + 冻结 1 列」。
func prime_for_projection(_ctrl) -> void:
	_turns = maxi(1, _first_pressure_turn) - 1
	_stacks = 0
	_last_pressure_turn = -1
	_cancel_empower = false


# 破甲：立即解冻 + 取消下一次强化攻击（下一次 H 拍降级为普通攻击）。
func on_armor_break(ctrl) -> void:
	_cancel_empower = true
	if int(ctrl.player_frost) > 0 or not ctrl.frozen_cols.is_empty():
		ctrl.player_frost = 0
		ctrl.frozen_cols.clear()
		for r in DuelController.REELS:
			ctrl.hud._refresh_cell(r, 0)
		ctrl.hud._log("🛡→❄ 护甲破碎：冻结随甲解除（本回合可正常转动）")
	ctrl.hud._log("🛡→⚔ 护甲破碎：下一次强化重击将被取消")


# 蓄势（下一次叠甲/冻结前的准备拍）→ 爆发（加压拍）→ 恢复（熔铸间隙）。
func rhythm_window(_ctrl) -> String:
	if recovery_window(_ctrl):
		return "恢复"
	if _last_pressure_turn >= 0 and _turns == _last_pressure_turn:
		return "爆发"
	if _stacks < _max_stacks:
		return "蓄势"
	return ""
