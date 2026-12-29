extends BossGimmick

const ICON := "⚖"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 三形态立绘（纯展示层，与阶段状态同步）：
#   罪业清算（P1）= 房间默认 art（boss_96_hd）；拷问心防（P2）= torture_hd；终极审判（P3）= judgment_hd。
const ART_TORTURE = preload("res://assets/characters/grand_inquisitor/torture_hd.png")
const ART_JUDGMENT = preload("res://assets/characters/grand_inquisitor/judgment_hd.png")
const ART_SCALE := 2.5
# W11a（2026-12-07）：固定循环 A H A（房间 intent_cycle）；罪业只读「空转」与「重复同符号」。

# 幕三 BOSS·耻辱审判官「罪业清算」（shame_counter，2026-08-10 定稿，草案原型 §11 毒性耻感）：
# W11a：固定循环 A H A（零 RNG）。罪业只读两件事——空转（本回合未造成伤害）与
#   重复同符号（同一回合三列里 ≥2 列 resource_path 相同且属 damage/special，每回合最多 +1）；
#   不再对每次受击加罪。敌方攻击 ×（1 + 罪业 × sin_atk_per），线性不叠乘。
# P2 拷问心防（HP<66% 一次性）：剥盾提前 1 拍宣告（HUD「下回合剥盾」），下一回合执行；
#   攻击 ×phase2_atk_mult；剥盾与预告交替，预告/间隙回合保留护盾。
# P3 终极审判（HP<33% 一次性）：罪业归零；玩家血量 ≤ max×low_hp_ratio 时本回合敌方伤害额外 ×low_hp_mult；
#   循环本身仍为 A H A，攻击不停。
# 与无名虚空（装备剥夺）错位：本 BOSS 验收「失误问责」——罪业来自玩家自己的空转/重复同符号，越拖越痛。
# T24 参数化：sin_atk_per/phase2_*/phase3_*/low_hp_ratio/low_hp_mult 读 gimmick_params。
# 单侧性纪律：只操作本 BOSS 的 enemy_hp/enemy_intent/boss_atk_mult + 玩家侧护盾/血量读取（惩罚语义），无跨侧共享。

var _sin_atk_per := 0.08
var _phase2_hp_ratio := 0.66
var _phase2_atk_mult := 0.9
var _phase3_hp_ratio := 0.33
var _phase3_atk_mult := 1.0
var _low_hp_ratio := 0.5
var _low_hp_mult := 2.0
var _sins := 0
var _phase2 := false
var _phase3 := false
var _last_enemy_hp := 0.0     # 空转检测基准：玩家结算前 enemy_hp
# W11a：P2 剥盾预告——本拍公开「下回合剥盾」，下一拍才执行；两拍交替。
var _peel_pending := false
# Step 5：P3 入场清算罪业（归零）并留一回合喘息。
var _recovery_pending := false
var _recovering := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_sin_atk_per = float(p.get("sin_atk_per", 0.08))
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.66))
	_phase2_atk_mult = float(p.get("phase2_atk_mult", 0.9))
	_phase3_hp_ratio = float(p.get("phase3_hp_ratio", 0.33))
	_phase3_atk_mult = float(p.get("phase3_atk_mult", 1.0))
	_low_hp_ratio = float(p.get("low_hp_ratio", 0.5))
	_low_hp_mult = float(p.get("low_hp_mult", 2.0))
	_sins = 0
	_phase2 = false
	_phase3 = false
	_peel_pending = false
	_recovery_pending = false
	_recovering = false
	_last_enemy_hp = float(ctrl.enemy_hp)
	ctrl.hud._log("⚖ 耻辱审判官：罪业清算——空转/重复同符号记罪 +1（攻击 ×(1+罪业×%s)）；HP<%d%% 拷问心防（提前1拍预告剥盾），HP<%d%% 终极审判（血线 ×%s）" % [_sin_atk_per, int(_phase2_hp_ratio * 100), int(_phase3_hp_ratio * 100), _low_hp_mult])

func on_turn_begin(ctrl) -> void:
	_recovering = _recovery_pending
	_recovery_pending = false
	if _phase2:
		# 拷问心防：先预告、下一拍执行；两拍交替。预告拍与间隙拍都保留护盾。
		if _recovering:
			ctrl.hud._log("⚖ 拷问间隙：本回合不剥盾（恢复/输出窗口）")
			_recovering = true
		elif _peel_pending:
			_peel_pending = false
			if ctrl.player_shield > 0:
				ctrl.player_shield = 0
				ctrl.ward_element = "none"
				ctrl.hud._log("⚖ 拷问心防：护盾剥离（预告兑现）")
			else:
				ctrl.hud._log("⚖ 拷问心防：无盾可剥（预告兑现）")
		else:
			_peel_pending = true
			_recovering = true
			ctrl.hud._log("⚖ 拷问预告：下回合剥盾——本回合保留护盾，可补盾/治疗或抢先输出")
	# 罪业乘区 × 阶段基础倍率 ×（P3 血线审判）
	var base_mult: float = _phase3_atk_mult if _phase3 else (_phase2_atk_mult if _phase2 else 1.0)
	ctrl.boss_atk_mult = base_mult * (1.0 + _sins * _sin_atk_per)
	if _phase3 and ctrl.player_hp <= int(float(ctrl.player_hp_max) * _low_hp_ratio):
		ctrl.boss_atk_mult *= _low_hp_mult
		ctrl.hud._log("⚖ 终极审判：血线之下——本回合伤害额外 ×%s！" % _low_hp_mult)
	# 循环意图由 RoomData.intent_cycle 提供（A H A）；阶段切换不改本拍已公布意图。
	_last_enemy_hp = float(ctrl.enemy_hp)   # 空转检测基准：玩家结算前快照

func on_turn_resolved(ctrl) -> void:
	# 罪业来源①：空转——玩家结算后 enemy_hp 未变化 = 本回合无伤害。
	if float(ctrl.enemy_hp) >= _last_enemy_hp - 0.5:
		_sins += 1
		ctrl.hud._log("⚖ 罪业+1（空转）：当前罪业 %d——敌方攻击 ×%s" % [_sins, 1.0 + _sins * _sin_atk_per])
	# 罪业来源②：重复同符号——同一回合三列里 ≥2 列 resource_path 相同且属 damage/special。
	# 每回合最多 +1（本函数每次结算只判一次）。
	if _has_duplicate_symbol(ctrl):
		_sins += 1
		ctrl.hud._log("⚖ 罪业+1（重复同符号）：当前罪业 %d——敌方攻击 ×%s" % [_sins, 1.0 + _sins * _sin_atk_per])
	_last_enemy_hp = float(ctrl.enemy_hp)


# 重复同符号：只看 damage/special，按 resource_path 判重（W11a 口径）。
func _has_duplicate_symbol(ctrl) -> bool:
	var seen := {}
	var grid = ctrl.grid
	if grid == null:
		return false
	for col in DuelController.REELS:
		if col >= grid.size() or not (grid[col] is Array) or (grid[col] as Array).is_empty():
			continue
		var sym = grid[col][0]
		if sym == null:
			continue
		if not (String(sym.kind) in ["damage", "special"]):
			continue
		var key := String(sym.resource_path)
		if key == "":
			continue
		if seen.has(key):
			return true
		seen[key] = true
	return false

# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

# 阶段 5：直击/穿透/DoT/元素爆发/自损统一在最早扣血点（写入 HP 后、死亡判定前）
# 同步 P2→P3；同一次扣血跨两阈值也必须顺序进入 P3，不得只进 P2 跳过 P3。
func sync_phase_before_clamp(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	if not _phase2 and _phase2_hp_ratio > 0.0 and ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		# W11a：本拍只宣告「下回合剥盾」，不立即清盾——预告拍玩家的护盾仍生效。
		_peel_pending = true
		_recovery_pending = false
		ctrl.boss_atk_mult = _phase2_atk_mult * (1.0 + _sins * _sin_atk_per)
		# W1/C6：阶段切换不得改本回合已公布的意图
		ctrl.hud._log("⚖ 拷问预告：下回合剥盾——攻击 ×%s；本回合行动与护盾均不变" % _phase2_atk_mult)
		ctrl.hud._popup("⚖ 拷问心防！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	if _phase2 and not _phase3 and _phase3_hp_ratio > 0.0 and ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase3_hp_ratio):
		_phase3 = true
		_sins = 0                      # Step 5：终极审判前清算——罪业归零
		_recovery_pending = true       # 下一回合喘息（不追加罪业压力）
		_peel_pending = false
		ctrl.boss_atk_mult = _phase3_atk_mult * (1.0 + _sins * _sin_atk_per)
		# W1/C6：阶段切换不得改本回合已公布的意图；A H A 循环照常，攻击不停
		ctrl.hud._log("⚖ 终极审判：罪无可赦——罪业归零，攻击 ×%s，玩家血量 ≤%d%% 时伤害再 ×%s；循环 A H A 不停，本回合行动不变" % [_phase3_atk_mult, int(_low_hp_ratio * 100), _low_hp_mult])
		ctrl.hud._popup("⚖ 终极审判！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	# 三形态立绘（纯展示层）：P2 拷问心防 / P3 终极审判；同一次扣血跨两阈值时只切最终形态。
	if _phase3:
		_show_art(ctrl, ART_JUDGMENT)
	elif _phase2:
		_show_art(ctrl, ART_TORTURE)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


func recovery_window(_ctrl) -> bool:
	return _recovering


func rhythm_window(_ctrl) -> String:
	return "恢复" if _recovering else ""


func recovery_title(_ctrl) -> String:
	return "审判间隙"


func recovery_detail(_ctrl) -> String:
	return "本回合不剥盾、不追加罪业压力；可治疗、补盾或集中输出。"


# P1-2：供 HUD 无字舞台提示读取的纯只读快照（不写任何字段、不改 RNG）。
func hud_visual_state() -> Dictionary:
	return {
		"kind": "shame_counter",
		"sins": _sins,
		"peel_pending": _peel_pending,
		"phase2": _phase2,
		"phase3": _phase3,
	}
