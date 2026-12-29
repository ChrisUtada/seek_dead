extends BossGimmick

const ICON := "🕳"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 三形态立绘（纯展示层，与阶段状态同步）：
#   噩梦侵袭（P1）= 房间默认 art（idle_01_hd）；闪回暴走（P2）= flashback_hd；深渊吞噬（P3）= devour_hd。
const ART_FLASHBACK = preload("res://assets/characters/abyss_watcher/flashback_hd.png")
const ART_DEVOUR = preload("res://assets/characters/abyss_watcher/devour_hd.png")
const ART_SCALE := 2.5
# W11a（2026-12-07）：三阶段共用固定循环 A A H（房间 intent_cycle），不再使用按阶段意图表。
# 注废（boss_trash）仍每拍追加；列号在宣告期用 declared_reel() 确定并随意图送出（零 RNG）。

# 幕三 BOSS·深渊监视者「深渊侵蚀」三阶段（2026-08-10 定稿，草案原型 §9 PTSD）：
# 固定循环 A A H + 每拍注废（W11a）。

# P1 噩梦侵袭（HP 100%→66%）：每回合向转轮注入废铁（量 = 池大小 × (base_ratio + 残血比例×low_hp_bonus)，
#   上限 max_trash）——稀释「进池类无天花板」，带越多武器侵蚀越狠（稀释刹车）。
# P2 闪回暴走（HP<66% 一次性）：W11a 改为确定性节奏——每 3 拍预告一次「下拍闪回」，
#   预告当拍不重转，下一拍停轮强制免费重转（停轮作废、玩家二次按停；duel_controller 经
#   consume_flashback 消费）+ 注废 ×phase2_trash_mult + 护甲 35→40。
# P3 深渊吞噬（HP<33% 一次性）：注废 ×phase3_trash_mult（按工单口径 P3 = ×2，不再与 P2 叠乘）+
#   攻击 ×phase3_atk_mult + 护甲 40→45；循环本身均为直接攻击，每拍必有输出。
# 与 Act2 双阶段 BOSS（换轴）错位：三阶段同轴加深，验收「池稀释对抗」（洗盘/少带/穿透）。
# T24 参数化：全部数值读 gimmick_params（现状硬编码 const 迁入）；参数缺省 = 单阶段行为不变（教学回归）。
# 单侧性纪律：只操作本 BOSS 的 boss_trash/enemy_armor/enemy_intent/boss_atk_mult（敌人侧），无跨侧共享。

var _base_ratio := 0.10
var _low_hp_bonus := 0.30
var _max_trash := 24
var _phase2_hp_ratio := 0.66
var _phase2_trash_mult := 1.5
var _phase2_flashback_chance := 0.5   # 兼容字段：W11a 起不再读取（改为每 3 拍确定性预告）
var _phase2_armor := 40
var _phase3_hp_ratio := 0.33
var _phase3_trash_mult := 2.0
var _phase3_atk_mult := 1.3
var _phase3_armor := 45
var _phase2 := false
var _phase3 := false
var _flashback_pending := false
var _flashback_armed := false   # W11a：本拍是「预告拍」，下一拍停轮才重转
var _p2_turn := 0               # W11a：P2 内拍数（每 3 拍预告一次）
var last_trash_reel := -1       # W11a：本拍注废宣告列（declared_reel，只读展示/断言）
# Step 5：强制重转/高阶吞噬后的下一回合不追加注废（真实恢复窗）。
var _skip_trash_next := false
var _recovering := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	_base_ratio = float(p.get("base_ratio", 0.10))
	_low_hp_bonus = float(p.get("low_hp_bonus", 0.30))
	_max_trash = int(p.get("max_trash", 24))
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.66))
	_phase2_trash_mult = float(p.get("phase2_trash_mult", 1.5))
	_phase2_flashback_chance = float(p.get("phase2_flashback_chance", 0.5))
	_phase2_armor = int(p.get("phase2_armor", 40))
	_phase3_hp_ratio = float(p.get("phase3_hp_ratio", 0.33))
	_phase3_trash_mult = float(p.get("phase3_trash_mult", 2.0))
	_phase3_atk_mult = float(p.get("phase3_atk_mult", 1.3))
	_phase3_armor = int(p.get("phase3_armor", 45))
	_phase2 = false
	_phase3 = false
	_flashback_pending = false
	_flashback_armed = false
	_p2_turn = 0
	last_trash_reel = -1
	_skip_trash_next = false
	_recovering = false
	ctrl.boss_trash = 0
	var phase_txt := ""
	if _phase2_hp_ratio > 0.0:
		phase_txt = "；HP<%d%% 闪回暴走（每3拍预告，下拍强制重转），HP<%d%% 深渊吞噬（废铁×2+高攻×%s）" % [int(_phase2_hp_ratio * 100), int(_phase3_hp_ratio * 100), _phase3_atk_mult]
	ctrl.hud._log("🕳 深渊侵蚀：循环 A A H，每回合向转轮注入废铁，池越大/血越低注入越多%s" % phase_txt)

func on_turn_begin(ctrl) -> void:
	_recovering = _skip_trash_next
	_skip_trash_next = false
	_flashback_pending = false
	# W11a：闪回改为每 3 拍预告一次的确定性节奏（零 RNG）。预告拍只公开信息，
	# 下一拍停轮才真正强制重转；phase2_flashback_chance 字段保留但不再读取。
	if _phase2 and not _phase3:
		_p2_turn += 1
		if _flashback_armed:
			_flashback_armed = false
			_flashback_pending = true
			ctrl.hud._log("🕳 闪回暴走：本拍停轮将强制重转（预告兑现）")
		elif _p2_turn % 3 == 0:
			_flashback_armed = true
			ctrl.hud._log("👁 闪回预告：下一拍停轮将强制重转——本拍不重转，可先净化/整理转轮")
	else:
		_flashback_armed = false
	# W11a：注废列号在宣告期确定（declared_reel，零 RNG），随意图送到 HUD/断言。
	last_trash_reel = int(ctrl.status_system.declared_reel())
	if ctrl.enemy_intent is Dictionary:
		ctrl.enemy_intent["trash_reel"] = last_trash_reel
	var hp_ratio: float = float(ctrl.enemy_hp) / float(ctrl.enemy_hp_max)
	var ratio: float = _base_ratio + (1.0 - hp_ratio) * _low_hp_bonus
	if _phase3:
		ratio *= _phase3_trash_mult
	elif _phase2:
		ratio *= _phase2_trash_mult
	var add: int = int(round(ctrl.pool.size() * ratio))
	if _recovering:
		ctrl.hud._log("🕳 深渊喘息：本回合不追加注废（净化/输出窗口）")
	else:
		ctrl.boss_trash = mini(_max_trash, ctrl.boss_trash + add)
		if add > 0:
			ctrl.hud._log("🕳 深渊侵蚀 +%d 废铁（注废列 %d，池 %d，HP %d%%）" % [add, last_trash_reel + 1, ctrl.pool.size(), int(hp_ratio * 100)])
	# 阶段倍率（循环意图由 RoomData.intent_cycle 提供，均为直接攻击）
	ctrl.boss_atk_mult = _phase3_atk_mult if _phase3 else 1.0

# W11b F3：投影单拍固定为 P1 注废（不复制房级 P2/P3 的护甲/倍率切换）。
func prime_for_projection(_ctrl) -> void:
	_phase2 = false
	_phase3 = false
	_flashback_pending = false
	_flashback_armed = false
	_p2_turn = 0
	_skip_trash_next = false
	_recovering = false


# W1/C7（2026-12-06）：阶段阈值必须能从任何扣血路径推进（DoT/元素爆发/道具走
# apply_enemy_hp_floor → on_hp_changed），不能只挂在玩家直击的 on_damaged 上，否则阶段会被旁路延后一回合。
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

# 阶段 5：直击/穿透/DoT/元素爆发/自损统一在最早扣血点（写入 HP 后、死亡判定前）
# 同步 P2→P3；同一次扣血跨两阈值也必须顺序进入 P3，不得只进 P2 跳过 P3。
func sync_phase_before_clamp(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	if not _phase2 and _phase2_hp_ratio > 0.0 and ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		ctrl.enemy_armor_max = _phase2_armor
		ctrl.enemy_armor = _phase2_armor
		ctrl.boss_atk_mult = 1.0
		# W1/C6：阶段切换不得改本回合已公布的意图（下一回合 on_turn_begin 起改用 P2 意图表）
		ctrl.hud._log("🕳 闪回暴走：噩梦闪回——停轮将被强制重转，注废加速，护甲 %d；本回合行动不变" % _phase2_armor)
		ctrl.hud._popup("🕳 闪回暴走！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	if _phase2 and not _phase3 and _phase3_hp_ratio > 0.0 and ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase3_hp_ratio):
		_phase3 = true
		_flashback_armed = false
		_flashback_pending = false
		_p2_turn = 0
		_skip_trash_next = true   # Step 5：高阶吞噬后的下一回合不追加注废
		ctrl.enemy_armor_max = _phase3_armor
		ctrl.enemy_armor = _phase3_armor
		ctrl.boss_atk_mult = _phase3_atk_mult
		# W1/C6：阶段切换不得改本回合已公布的意图
		ctrl.hud._log("🕳 深渊吞噬：废铁注入翻倍，攻击 ×%s，护甲 %d——终局降临；本回合行动不变" % [_phase3_atk_mult, _phase3_armor])
		ctrl.hud._popup("🕳 深渊吞噬！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	# 三形态立绘（纯展示层）：P2 闪回暴走 / P3 深渊吞噬；同一次扣血跨两阈值时只切最终形态。
	if _phase3:
		_show_art(ctrl, ART_DEVOUR)
	elif _phase2:
		_show_art(ctrl, ART_FLASHBACK)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


# duel_controller 停轮后、结算前调用：返回 true 则本次停轮作废强制重转（消费标志，每回合至多一次）
func consume_flashback() -> bool:
	if not _flashback_pending:
		return false
	_flashback_pending = false
	_skip_trash_next = true   # Step 5：强制重转后的下一回合不追加注废
	return true


func recovery_window(_ctrl) -> bool:
	return _recovering


func rhythm_window(_ctrl) -> String:
	return "恢复" if _recovering else ""


func recovery_title(_ctrl) -> String:
	return "深渊喘息"


func recovery_detail(_ctrl) -> String:
	return "本回合不追加注废；可净化、解除干扰或趁空档集中输出。"


# P1-2：供 HUD 无字舞台提示读取的纯只读快照（不写任何字段、不改 RNG）。
func hud_visual_state() -> Dictionary:
	return {
		"kind": "abyss_erosion",
		"warn": _flashback_armed,
		"pending": _flashback_pending,
		"flashback_imminent": _flashback_armed or _flashback_pending,
	}
