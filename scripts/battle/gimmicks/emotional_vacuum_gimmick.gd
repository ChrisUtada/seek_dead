extends BossGimmick

const ICON := "⚫"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 两形态立绘（纯展示层）：P1 情感剥离 = 房间默认 art（idle_01_hd）；P2 全面麻木（<50%）= sealed_hd。
const ART_SEALED = preload("res://assets/characters/nameless_void/sealed_hd.png")
const ART_SCALE := 2.5

# 幕二 BOSS·无名虚空「情感剥离」（emotional_vacuum，W10 2026-12-07 周期封锁）：
# **永久剥夺改为周期封锁**——固定循环 A A H；每 3 拍封锁 1 拍（第 3 拍开始），封锁提前 1 拍公开、到期自动恢复。
#   封锁拍：攻击 ×0.7（有代价的低压拍），玩家一侧被封锁：
#     P1（HP≥50%）：封护符（deprived_level=1，本拍有效）。
#     P2（HP<50%）：护符/技能交替封锁——护符拍 deprived_level=1；技能拍 deprived_level=2 并把技能符号
#       暂时移出转轮带（build_strips），下一拍自动重建恢复。
# 与茧居石雕（节奏窗口）错位：本 BOSS 验收「装备独立性」——封锁拍之外靠武器/消耗品/目押。
# 单侧性纪律：只操作本 BOSS 的 enemy_intent/boss_atk_mult + 玩家侧剥夺开关（惩罚语义），无跨侧共享。

var _phase2_hp_ratio := 0.5
var _seal_every := 3
var _seal_no_attack_mult := 0.7
var _p2_atk_mult := 0.85
var _p2_armor := 32
var _turns := 0
var _phase2 := false
var _active := false
var _seal_this_turn := false
var _warned_next := false     # 本拍是否已公开「下一拍封锁」预告
var _seal_kind := ""          # "" / "charms" / "skills"
var _p2_seal_index := 0
var _skill_strips_out := false
var _restore_pending := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.5))
	_seal_every = maxi(1, int(p.get("seal_every", 3)))
	_seal_no_attack_mult = float(p.get("seal_attack_mult", 0.7))
	_p2_atk_mult = float(p.get("p2_atk_mult", 0.85))
	_p2_armor = int(p.get("p2_armor", 32))
	_turns = 0
	_phase2 = false
	_active = true
	_seal_this_turn = false
	_seal_kind = ""
	_p2_seal_index = 0
	_skill_strips_out = false
	_restore_pending = false
	ctrl.deprived_level = 0
	ctrl.hud._log("⚫ 无名虚空：情感封锁改为周期制——每 %d 拍封锁 1 拍（提前 1 拍公开、到期自动恢复）；HP<%d%% 护符/技能交替封锁" % [
		_seal_every, int(_phase2_hp_ratio * 100)])

func on_turn_begin(ctrl) -> void:
	# 勇者的阴影投影：复刻实例不调 on_room_start——保持旧的中性行为，不改写意图/剥夺。
	if not _active:
		ctrl.boss_atk_mult = 1.0
		return
	_turns += 1
	_seal_this_turn = false
	_warned_next = false
	# 到期自动恢复：技能带重建 + 剥夺开关复位。
	if _restore_pending:
		_restore_pending = false
		ctrl.deprived_level = 0
		if _skill_strips_out:
			_skill_strips_out = false
			_rebuild_strips(ctrl)
			ctrl.hud._log("⚫ 封锁解除：技能符号回到转轮带")
	# 提前 1 拍预告
	if (_turns + 1) % _seal_every == 0:
		var kind_next := _next_seal_kind()
		_warned_next = true
		ctrl.hud._log("⚫ 封锁预警：下一拍封锁%s（提前 1 拍公开，攻击降至 ×%s）" % [
			"护符" if kind_next == "charms" else "技能", _seal_no_attack_mult])
	if _turns % _seal_every == 0:
		_seal_this_turn = true
		# 先按当前轮次取封锁种类，再推进轮次——否则「提前 1 拍预告」与实际封锁不同步。
		_seal_kind = _next_seal_kind()
		if _phase2:
			_p2_seal_index = (_p2_seal_index + 1) % 2
		_apply_seal(ctrl, _seal_kind)
		ctrl.boss_atk_mult = _seal_no_attack_mult
		ctrl.hud._log("⚫ 情感封锁：本拍封锁%s——敌人攻击 ×%s（代价拍）" % [
			"护符" if _seal_kind == "charms" else "技能", _seal_no_attack_mult])
		return
	ctrl.boss_atk_mult = _p2_atk_mult if _phase2 else 1.0

func _next_seal_kind() -> String:
	if not _phase2:
		return "charms"
	return "charms" if _p2_seal_index % 2 == 0 else "skills"

func _apply_seal(ctrl, kind: String) -> void:
	if kind == "charms":
		ctrl.deprived_level = 1
		_restore_pending = true
		ctrl.hud._log("⚫ 护符封锁：本拍护符被动全部失效（下一拍自动恢复）")
		return
	ctrl.deprived_level = 2
	_skill_strips_out = true
	_rebuild_strips(ctrl)
	_restore_pending = true
	ctrl.hud._log("⚫ 技能封锁：本拍技能符号移出转轮带（下一拍自动重建）")

func _rebuild_strips(ctrl) -> void:
	ctrl._build_pool(ctrl.selected_loadout)
	ctrl.reel_system.build_strips()
	ctrl.reel_system.reset_grid()
	ctrl.hud._refresh_meta()

# W11b F3：投影实例没有 on_room_start——按次激活并预热到封锁拍，保证本次必出护符封锁。
func prime_for_projection(ctrl) -> void:
	_active = true
	_turns = maxi(1, _seal_every) - 1
	_phase2 = false
	_seal_this_turn = false
	_warned_next = false
	_seal_kind = ""
	_p2_seal_index = 0
	_skill_strips_out = false
	_restore_pending = false
	if ctrl != null:
		ctrl.deprived_level = 0


# W11b F3：投影只持续本拍——回合收口时恢复剥夺开关与技能带。
func on_projection_end(ctrl) -> void:
	_restore_pending = false
	_seal_this_turn = false
	if ctrl == null:
		return
	ctrl.deprived_level = 0
	if _skill_strips_out:
		_skill_strips_out = false
		_rebuild_strips(ctrl)
		ctrl.hud._log("⚫ 封锁解除：技能符号回到转轮带")


# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	if _phase2 or _phase2_hp_ratio <= 0.0:
		return
	if ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		ctrl.enemy_armor_max = _p2_armor
		ctrl.enemy_armor = _p2_armor
		ctrl.boss_atk_mult = _p2_atk_mult
		ctrl.hud._log("⚫ 全面麻木：护甲 %d，攻击 ×%s——封锁升级为护符/技能交替" % [_p2_armor, _p2_atk_mult])
		ctrl.hud._popup("⚫ 全面麻木！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
		_show_art(ctrl, ART_SEALED)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


func recovery_window(_ctrl) -> bool:
	return _seal_this_turn


func rhythm_window(_ctrl) -> String:
	return "恢复" if _seal_this_turn else ""


func recovery_title(_ctrl) -> String:
	return "麻木静默"


func recovery_detail(_ctrl) -> String:
	return "封锁拍攻击降至 %d%% 且不追加干扰；但本拍护符/技能被封锁，可用基本符号与消耗品过渡。" % int(round(_seal_no_attack_mult * 100.0))


# P1-2：供 HUD 无字舞台提示读取的纯只读快照（不写任何字段、不改 RNG）。
func hud_visual_state() -> Dictionary:
	return {
		"kind": "emotional_vacuum",
		"active": _active,
		"seal_this_turn": _seal_this_turn,
		"seal_kind": _seal_kind,
		"warn_next": _warned_next,
		"warn_kind": _next_seal_kind() if _warned_next else "",
	}
