extends BossGimmick

const ICON := "⚔"
# 两形态立绘（纯展示层，仅炎爆群王）：P1 火焰 = 房间默认 art；P2<45% 转阶段切 ice_hd（寒冰形态）。
const ART_SWARMKING_ICE = preload("res://assets/characters/a2_elite_swarmking_fire/ice_hd.png")
const ART_SWARMKING_SCALE := 2.5

# ============================================================================
# W9 精英 12 只 · 专用机制模块（2026-12-07）
# 内容基准：docs/全量怪物优化_逐敌定稿草案_2026-12-06.md §3
#
# 口径（W9 C 组）：
#   - 共享/既有 gimmick 脚本一律不改；12 只全部改挂本模块，用 gimmick_params.trait 分派。
#   - 每只都配 intent_cycle，非攻击机制（锁轮/注废）只由循环拍产出；本模块不做类型重掷。
#   - 循环路径零 RNG：列号用 status_system.declared_reel()（turn+room 决定），不做 randf/randi。
#   - 覆写只做「直接攻击 ↔ 直接攻击」的值/类型交换（重击延后、P2 换循环），
#     IntentDirector.finalize 的非攻击白名单不受影响。
#   - 自损统一走 enemy_self_damage / enemy_self_damage_after（钳 1 HP，不判胜）。
#
# trait 清单：
#   han_tie    寒铁精英   L A H   叠甲+冻列 → ×1.5 必兑现 → 普通；破甲=解冻+强化延后 1 拍
#   du_yi      毒疫术士   A A A   攻击挂毒+毒雾（双路）/ 8 层 24 伤 / 爆炸前 1 拍预告 / 停毒 1 拍
#   xiu_tie    锈铁傀儡   A L H   补甲 → 冻+腐蚀 → 重击；破甲=解腐蚀+重击延后 1 拍
#   fu_zhi     腐殖巨蠕   A A A   持续毒压；每 4 拍第 4 拍预告剥离，下拍执行
#   yuan_hexer 深渊咒师   L H A   锁列+污染（注废）；下一拍强化攻击 ×1.45 必兑现
#   yan_bao    炎爆群王   P1 A A H / P2 A H A  P1 每 3 拍自损 3%；P2<45% 切冰+28 甲+直伤 ×0.90
#   yong_zhe   深渊咏者   L H A   固定锁列咏唱 → 下一拍重击；另外两列成对/同元素即打断
#   xie_song   邪颂祭司   A H A A 每 4 拍第 2 拍自损 4% → +3 毒 → 本次重击 ×1.5
#   zhuang_jia 终末庄家   J A H   发牌（注废+反噬 2 回合，每次 3% maxHP）→ 跟注 → 收注重击 ×1.25
#   sheng_dun  圣盾守关   L A H   入场 30 甲/补甲+锁列 → 真实攻击 → 强化重击 ×1.65；破甲=取消强化+恢复 1 拍
#   yan_mie    湮灭领主   H A A   重击（每循环 +10%，上限 +40%）→ ×0.8 虚弱拍 → 普通；自损 6%
#   zhong_yan  终焉守望   A L H   目盲拍只普通攻击 → 锁 1 列 → 锁后重击（附加 20% 护盾穿透）
# ============================================================================

const DIRECT := ["attack", "heavy", "double"]

var _trait := ""
var _params: Dictionary = {}
var _armor_stacks := 0
var _empowered := false        # 寒铁/圣盾：下一次强化攻击待兑现
var _delay_boost := false      # 寒铁：破甲后强化延后 1 拍
var _delay_heavy := false      # 锈铁：破甲后重击延后 1 拍
var _delayed_heavy := false    # 锈铁：延后的重击在下一个攻击拍兑现
var _pause_left := 0           # 毒：停毒拍数
var _bombed := false
var _preview_strip := false    # 腐殖：本拍已预告，下拍剥离
var _preview_label := ""
var _lock_col := -1            # 咏者：固定锁列
var _chanting := false
var _phase2 := false           # 群王
var _last_heavy_cycle := -1    # 领主：已兑现的重击循环序号
var _weak_next := false        # 领主：下一拍 ×0.8
var _recovering := false       # 圣盾：恢复窗
var _recovery_next := false


func on_room_start(ctrl) -> void:
	var room: RoomData = ctrl.current_room
	_params = room.gimmick_params if room != null else {}
	_trait = String(_params.get("trait", ""))
	_armor_stacks = 0
	_empowered = false
	_delay_boost = false
	_delay_heavy = false
	_delayed_heavy = false
	_pause_left = 0
	_bombed = false
	_preview_strip = false
	_preview_label = ""
	_lock_col = -1
	_chanting = false
	_phase2 = false
	_last_heavy_cycle = -1
	_weak_next = false
	_recovering = false
	_recovery_next = false
	match _trait:
		"du_yi":
			ctrl.player_dot_bomb_stacks = int(_params.get("bomb_stacks", 8))
		"sheng_dun":
			var entry: int = int(_params.get("entry_armor", 30))
			ctrl.enemy_armor_max += entry
			ctrl.enemy_armor += entry
		"zhuang_jia":
			ctrl.backlash_hp_pct = float(_params.get("backlash_pct", 0.03))
		"xiu_tie":
			# 阶段 1：锈铁腐蚀收益 -35%（默认腐蚀仍是 -25%）。
			ctrl.debuffs.corrode_mult = float(_params.get("corrode_mult", 0.75))
	ctrl.hud._log("⚔ %s：%s" % [String(ctrl.enemy_name), _intro()])


func _intro() -> String:
	match _trait:
		"han_tie": return "寒铁节律：锁轮拍叠甲+冻结 1 列 → 下一拍强化攻击 ×%s → 重击；破甲会解冻并把强化延后 1 拍" % _params.get("boost", 1.5)
		"du_yi": return "毒疫双路：攻击挂毒 +1、毒雾每回合 +1；%d 层爆炸 -%d；爆炸前 1 拍公开层数，爆炸后停毒 1 拍" % [
			int(_params.get("bomb_stacks", 8)), int(_params.get("bomb_dmg", 24))]
		"xiu_tie": return "锈铁节律：攻击拍补甲 → 锁轮拍冻结+腐蚀（护盾收益 -%d%%）→ 重击；破甲解除腐蚀并把重击延后 1 拍" % int(round((1.0 - float(_params.get("corrode_mult", 0.75))) * 100.0))
		"fu_zhi": return "腐殖毒压：每回合挂毒；每 4 拍第 4 拍预告剥离一个增益，下拍执行（可提前用掉）"
		"shen_yuan_hexer": return "咒师污染：锁轮拍锁 1 列并注废；下一拍强化攻击 ×%s 必兑现" % _params.get("attack_mult", 1.45)
		"yan_bao": return "群王节律：P1 每 3 拍自损 3%%；HP<%d%% 切冰+%d 甲，循环改为 A H A（直伤 ×%s、重击更密）" % [int(round(float(_params.get("p2_ratio", 0.45)) * 100.0)), int(_params.get("p2_armor", 28)), _params.get("p2_atk_mult", 0.90)]
		"yong_zhe": return "咏者咏唱：固定锁同一列 → 下一拍重击；用另外两列凑成「对子/同元素」可打断并清空护甲"
		"xie_song": return "邪颂献祭：每 4 拍第 2 拍自损 %d%% → 玩家 +%d 毒 → 本次重击 ×%s" % [int(round(float(_params.get("self_pct", 0.04)) * 100.0)), int(_params.get("self_poison_stacks", 3)), _params.get("boost", 1.5)]
		"zhuang_jia": return "庄家发牌：注废 1 列并施加反噬 %d 回合（每次 %d%% maxHP）→ 跟注 → 收注重击 ×%s" % [int(_params.get("backlash_turns", 2)), int(round(float(_params.get("backlash_pct", 0.03)) * 100.0)), _params.get("heavy_mult", 1.25)]
		"sheng_dun": return "守关节律：入场 %d 甲；锁轮拍补甲+锁列 → 真实攻击 → 强化重击 ×%s；破甲取消强化并开 1 拍恢复窗" % [int(_params.get("entry_armor", 30)), _params.get("boost", 1.65)]
		"yan_mie": return "湮灭重击：重击（每循环 +%d%%，上限 +%d%%）→ ×%s 虚弱拍 → 普通攻击；重击后自损 %d%%（不致死）" % [int(round(float(_params.get("heavy_step", 0.1)) * 100.0)), int(round(float(_params.get("heavy_cap", 0.4)) * 100.0)), _params.get("weak_mult", 0.8), int(round(float(_params.get("self_pct", 0.06)) * 100.0))]
		"zhong_yan": return "终焉节律：目盲拍只普通攻击 → 锁 1 列 → 锁后重击（附加 %d%% 护盾穿透）" % int(round(float(_params.get("heavy_pierce_pct", 0.2)) * 100.0))
	return "精英机制"


func on_turn_begin(ctrl) -> void:
	var t: int = int(ctrl.turn_count)
	var type := String(ctrl.enemy_intent.get("type", ""))
	_recovering = _recovery_next
	_recovery_next = false
	match _trait:
		"han_tie": _han_tie(ctrl, t, type)
		"du_yi": _du_yi(ctrl, t, type)
		"xiu_tie": _xiu_tie(ctrl, t, type)
		"fu_zhi": _fu_zhi(ctrl, t, type)
		"shen_yuan_hexer": _yuan_hexer(ctrl, t, type)
		"yan_bao": _yan_bao(ctrl, t, type)
		"yong_zhe": _yong_zhe(ctrl, t, type)
		"xie_song": _xie_song(ctrl, t, type)
		"zhuang_jia": _zhuang_jia(ctrl, t, type)
		"sheng_dun": _sheng_dun(ctrl, t, type)
		"yan_mie": _yan_mie(ctrl, t, type)
		"zhong_yan": _zhong_yan(ctrl, t, type)


# ---------------------------------------------------------------------------
# 1 寒铁精英 L A H
# ---------------------------------------------------------------------------
func _han_tie(ctrl, _t: int, type: String) -> void:
	var per: int = int(_params.get("per_stack", 4))
	var maxs: int = int(_params.get("max_stacks", 2))
	if type == "lock":
		if _armor_stacks < maxs:
			_armor_stacks += 1
			ctrl.enemy_armor_max += per
			ctrl.enemy_armor += per
			ctrl.hud._log("🛡 寒铁叠甲 +%d（%d/%d 层）" % [per, _armor_stacks, maxs])
		ctrl.player_frost = 1
		ctrl.hud._log("❄ 寒铁冻结 1 列（破甲可解）")
		_empowered = true
		return
	if type == "attack":
		if _empowered and _delay_boost:
			ctrl.hud._log("⏳ 寒铁：强化攻击仍在延后中（破甲后的第 1 拍）")
			return
		if _empowered:
			_empowered = false
			var v: int = int(round(float(ctrl.enemy_atk) * float(_params.get("boost", 1.5))))
			_set_intent(ctrl, "attack", v)
			ctrl.hud._log("💢 寒铁强化攻击 ×%s 必兑现（%d）" % [_params.get("boost", 1.5), v])
		return
	if type == "heavy" and _empowered and _delay_boost:
		_empowered = false
		_delay_boost = false
		var hv: int = int(round(float(_heavy_value(ctrl)) * float(_params.get("boost", 1.5))))
		_set_intent(ctrl, "heavy", hv)
		ctrl.hud._log("💢 寒铁延后的强化攻击在重击拍兑现（%d）" % hv)


func on_armor_break(ctrl) -> void:
	if _trait == "han_tie":
		if int(ctrl.player_frost) > 0:
			ctrl.player_frost = 0
			ctrl.frozen_cols.clear()
			ctrl.hud._log("🛡→❄ 寒铁护甲破碎：冻结解除")
		if _empowered:
			_delay_boost = true
			ctrl.hud._log("⏳ 寒铁破甲：本次强化攻击延后 1 拍")
	elif _trait == "xiu_tie":
		if _empowered:
			_empowered = false
		_delay_heavy = true
		ctrl.hud._log("⏳ 锈铁破甲：腐蚀解除，重击延后 1 拍")
	elif _trait == "sheng_dun":
		_empowered = false
		_recovery_next = true
		ctrl.hud._log("🛡 守关破甲：强化攻击取消，下一拍进入恢复窗")


# ---------------------------------------------------------------------------
# 2 毒疫术士 A A A
# ---------------------------------------------------------------------------
func _du_yi(ctrl, _t: int, type: String) -> void:
	var stacks: int = int(ctrl.player_status.get("poison", 0))
	var bomb_at: int = int(_params.get("bomb_stacks", 8))
	var bomb_dmg: int = int(_params.get("bomb_dmg", 24))
	var dot: int = int(_params.get("dot_per_turn", 1))
	# 1) 旧毒结算 + 爆炸
	if stacks > 0:
		var dmg: int = stacks * int(_params.get("dot_base", 1))
		ctrl.combat.enemy_deal_damage(dmg, "dot", "☣ 毒雾")
		ctrl.hud._log("☣ 毒雾侵蚀：%d 层 -%d（护盾可挡）" % [stacks, dmg])
		if stacks >= bomb_at:
			ctrl.player_status["poison"] = 0
			ctrl.combat.enemy_deal_damage(bomb_dmg, "dot", "☣ 毒层爆炸")
			ctrl.hud._log("☣ 毒层爆炸！-%d，层数清零" % bomb_dmg)
			_bombed = true
	# 2) 爆炸/停毒
	if _bombed:
		_bombed = false
		_pause_left = maxi(_pause_left, int(_params.get("pause_after_bomb_turns", 1)))
	if _pause_left > 0:
		_pause_left -= 1
		ctrl.hud._log("☣ 毒囊暴露：本拍停止挂毒（残余 %d 层照常结算）" % int(ctrl.player_status.get("poison", 0)))
		return
	# 3) 双路挂毒：毒雾 +1；攻击拍另 +1
	var add: int = maxi(0, dot - int(ctrl.charm_dot_reduce))
	if type == "attack":
		add += 1
	var now: int = int(ctrl.player_status.get("poison", 0)) + add
	ctrl.player_status["poison"] = now
	ctrl.hud._log("☣ 毒疫：玩家中毒 +%d 层（%d 层）" % [add, now])
	# 4) 爆炸前 1 拍公开
	if now >= bomb_at - 1:
		ctrl.hud._log("⚠ 毒层 %d/%d：下一拍爆炸 -%d！清净可解" % [now, bomb_at, bomb_dmg])


# ---------------------------------------------------------------------------
# 3 锈铁傀儡 A L H
# ---------------------------------------------------------------------------
func _xiu_tie(ctrl, _t: int, type: String) -> void:
	var per: int = int(_params.get("per_stack", 4))
	var maxs: int = int(_params.get("max_stacks", 2))
	if type == "attack":
		if _delayed_heavy:
			_delayed_heavy = false
			var hv: int = _heavy_value(ctrl)
			_set_intent(ctrl, "heavy", hv)
			ctrl.hud._log("💢 锈铁延后的重击在攻击拍兑现（%d）" % hv)
			return
		if _armor_stacks < maxs:
			_armor_stacks += 1
			ctrl.enemy_armor_max += per
			ctrl.enemy_armor += per
			ctrl.hud._log("🛡 锈铁补甲 +%d（%d/%d 层）" % [per, _armor_stacks, maxs])
		return
	if type == "lock":
		ctrl.player_frost = 1
		ctrl.apply_debuff("corrode")
		ctrl.hud._log("❄ 锈铁冻结 1 列并附加腐蚀（护盾收益 -%d%%）"
			% int(round((1.0 - float(_params.get("corrode_mult", 0.75))) * 100.0)))
		return
	if type == "heavy":
		if _delay_heavy:
			_delay_heavy = false
			_delayed_heavy = true
			var base: int = int(ctrl.enemy_atk)
			_set_intent(ctrl, "attack", base)
			ctrl.hud._log("⏳ 锈铁重击延后：本拍先以普通攻击落地（%d）" % base)


# ---------------------------------------------------------------------------
# 4 腐殖巨蠕 A A A
# ---------------------------------------------------------------------------
func _fu_zhi(ctrl, _t: int, type: String) -> void:
	var stacks: int = int(ctrl.player_status.get("poison", 0))
	var bomb_at: int = int(_params.get("bomb_stacks", 12))
	var bomb_dmg: int = int(_params.get("bomb_dmg", 20))
	var every: int = int(_params.get("strip_every", 4))
	if stacks > 0:
		var dmg: int = stacks * int(_params.get("dot_base", 1))
		ctrl.combat.enemy_deal_damage(dmg, "dot", "☣ 腐殖毒压")
		ctrl.hud._log("☣ 腐殖毒压：%d 层 -%d（护盾可挡）" % [stacks, dmg])
		if stacks >= bomb_at:
			ctrl.player_status["poison"] = 0
			ctrl.combat.enemy_deal_damage(bomb_dmg, "dot", "☣ 毒层爆炸")
			ctrl.hud._log("☣ 毒层爆炸！-%d，层数清零" % bomb_dmg)
			_bombed = true
	# 预告 → 下拍剥离
	if _preview_strip:
		_preview_strip = false
		ctrl.apply_debuff("strip")
		ctrl.hud._log("🪓 腐殖剥离：目标增益「%s」已被剥走" % _preview_label)
		_pause_left = maxi(_pause_left, 1)
	elif every > 0 and int(ctrl.turn_count) % every == 0:
		_preview_label = _next_buff_label(ctrl)
		_preview_strip = true
		ctrl.hud._log("👁 腐殖预告：下一拍剥离增益「%s」（可提前用掉）" % _preview_label)
	if _pause_left > 0:
		_pause_left -= 1
		ctrl.hud._log("☣ 腐殖停毒：本拍不挂新毒")
		return
	var add: int = maxi(1, int(_params.get("dot_per_turn", 1)) - int(ctrl.charm_dot_reduce))
	ctrl.player_status["poison"] = int(ctrl.player_status.get("poison", 0)) + add
	ctrl.hud._log("☣ 腐殖：玩家中毒 +%d 层（%d 层）" % [add, int(ctrl.player_status.get("poison", 0))])


func _next_buff_label(ctrl) -> String:
	var labels: Array[String] = []
	for k in ctrl.player_buffs.keys():
		var lab := "增益"
		if k != null and k is Object:
			var v = k.get("label")
			if v != null and String(v) != "":
				lab = String(v)
		labels.append(lab)
	labels.sort()
	return labels[0] if labels.size() > 0 else "任意增益"


# ---------------------------------------------------------------------------
# 5 深渊咒师 L H A
# ---------------------------------------------------------------------------
func _yuan_hexer(ctrl, t: int, type: String) -> void:
	if type == "lock":
		var col: int = _declared_reel(ctrl)
		ctrl.request_lock(col)
		_pollute_strip(ctrl, col)
		ctrl.hud._log("🌀 咒师锁轮：第 %d 列被锁并注入 1 废铁" % (col + 1))
		return
	if type == "heavy":
		var mult: float = float(_params.get("attack_mult", 1.45))
		var hv: int = int(round(float(_heavy_value(ctrl)) * mult))
		_set_intent(ctrl, "heavy", hv)
		ctrl.hud._log("💢 咒师强化攻击 ×%s 必兑现（%d）" % [mult, hv])
		return


func _pollute_strip(ctrl, col: int) -> void:
	var strips: Array = ctrl.reel_system.reel_strips
	if strips.size() <= col or strips[col].is_empty():
		return
	var idx: int = (int(ctrl.turn_count) + col) % strips[col].size()
	strips[col].insert(idx, [DuelController.TRASH_SYMBOL, "none"])


# ---------------------------------------------------------------------------
# 6 炎爆群王 P1 A A H / P2 A H A
# ---------------------------------------------------------------------------
func _yan_bao(ctrl, t: int, type: String) -> void:
	var idx: int = (t - 1) % 3
	if not _phase2:
		# P1：每 3 拍自损 3%（不致死）
		if t % 3 == 0:
			var want: int = maxi(1, int(round(float(ctrl.enemy_hp_max) * float(_params.get("self_pct", 0.03)))))
			var lost: int = ctrl.enemy_self_damage(want, "炎爆")
			if lost > 0:
				ctrl.hud._log("🔥 群王自损 %d（P1 高压代价）" % lost)
		return
	# P2：A H A
	var atk_mult: float = float(_params.get("p2_atk_mult", 0.90))
	if idx == 1:
		var hv: int = _heavy_value(ctrl)
		_set_intent(ctrl, "heavy", hv)
		ctrl.hud._log("🔥 群王 P2：重击拍（%d）" % hv)
	elif idx == 0 or idx == 2:
		var av: int = int(round(float(ctrl.enemy_atk) * atk_mult))
		_set_intent(ctrl, "attack", av)


func on_hp_changed(ctrl) -> void:
	if _trait != "yan_bao":
		return
	if _phase2:
		return
	var ratio: float = float(_params.get("p2_ratio", 0.45))
	if float(ctrl.enemy_hp) > float(ctrl.enemy_hp_max) * ratio:
		return
	_phase2 = true
	ctrl.enemy_element = "ice"
	var armor: int = int(_params.get("p2_armor", 28))
	ctrl.enemy_armor_max += armor
	ctrl.enemy_armor += armor
	ctrl.hud._log("❄ 群王转阶段：切冰、补 %d 甲，循环改为 A H A（直伤 ×%s）" % [armor, _params.get("p2_atk_mult", 0.90)])
	ctrl.hud._popup("❄ 群王转阶段！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
	_show_art(ctrl, ART_SWARMKING_ICE)


# 立绘切换（仅 yan_bao 转阶段调用；其他 11 只精英不经过此路径）。
func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SWARMKING_SCALE)


# ---------------------------------------------------------------------------
# 7 深渊咏者 L H A（A4 反制）
# ---------------------------------------------------------------------------
func _yong_zhe(ctrl, _t: int, type: String) -> void:
	if type == "lock":
		if _lock_col < 0:
			_lock_col = _declared_reel(ctrl)
		ctrl.request_lock(_lock_col)
		if ctrl.enemy_intent is Dictionary:
			ctrl.enemy_intent["reel"] = _lock_col
		_chanting = true
		ctrl.hud._log("🎼 咏者咏唱：第 %d 列被固定锁定；用另外两列凑「对子 / 同元素」可打断" % (_lock_col + 1))
		return
	if type == "heavy" and _chanting:
		_chanting = false
		if _chant_broken(ctrl):
			var av: int = int(ctrl.enemy_atk)
			_set_intent(ctrl, "attack", av)
			var cleared: int = int(ctrl.enemy_armor)
			ctrl.enemy_armor = 0
			ctrl.hud._log("🎵 咏唱被打断！另外两列满足「对子/同元素」→ 护甲清空（%d），本拍退化为普通攻击（%d）" % [cleared, av])


func _chant_broken(ctrl) -> bool:
	if _lock_col < 0:
		return false
	# 玩家网格 = 3 列 × 1 行（DuelController.ROWS=1）。判定「另外两列」：
	# 两格同符号 = 对子；两格同元素（非 none）= 同元素。
	var syms: Array = []
	var elems: Array = []
	for col in DuelController.REELS:
		if col == _lock_col:
			continue
		if ctrl.grid.size() <= col or (ctrl.grid[col] as Array).is_empty():
			syms.append(null)
			elems.append("none")
			continue
		syms.append(ctrl.grid[col][0])
		var el := "none"
		if ctrl.grid_elem.size() > col and (ctrl.grid_elem[col] as Array).size() > 0:
			el = String(ctrl.grid_elem[col][0])
		elems.append(el)
	if syms.size() != 2:
		return false
	if syms[0] != null and syms[0] == syms[1]:
		return true
	if String(elems[0]) != "none" and String(elems[0]) == String(elems[1]):
		return true
	return false


# ---------------------------------------------------------------------------
# 8 邪颂祭司 A H A A
# ---------------------------------------------------------------------------
func _xie_song(ctrl, t: int, type: String) -> void:
	if type != "heavy":
		return
	# 每 4 拍第 2 拍：自损 4% → +3 毒 → 本次重击 ×1.5
	if t % 4 != 2:
		return
	var want: int = maxi(1, int(round(float(ctrl.enemy_hp_max) * float(_params.get("self_pct", 0.04)))))
	var lost: int = ctrl.enemy_self_damage(want, "献祭")
	if lost > 0:
		var add: int = int(_params.get("self_poison_stacks", 3))
		ctrl.player_status["poison"] = int(ctrl.player_status.get("poison", 0)) + add
		ctrl.hud._log("🕯 邪颂献祭：自损 %d → 玩家 +%d 毒" % [lost, add])
	var mult: float = float(_params.get("boost", 1.5))
	var hv: int = int(round(float(_heavy_value(ctrl)) * mult))
	_set_intent(ctrl, "heavy", hv)
	ctrl.hud._log("💢 邪颂：本次重击强化 ×%s（%d）" % [mult, hv])


# ---------------------------------------------------------------------------
# 9 终末庄家 J A H
# ---------------------------------------------------------------------------
func _zhuang_jia(ctrl, _t: int, type: String) -> void:
	if type == "heavy":
		var mult: float = float(_params.get("heavy_mult", 1.25))
		var hv: int = int(round(float(_heavy_value(ctrl)) * mult))
		_set_intent(ctrl, "heavy", hv)
		ctrl.hud._log("🎴 庄家收注：重击 ×%s（%d）" % [mult, hv])
		return
	if type != "jam":
		return
	var col: int = _declared_reel(ctrl)
	ctrl.request_jam(col)
	ctrl.apply_debuff("backlash", int(_params.get("backlash_turns", 2)))
	ctrl.hud._log("🎴 庄家发牌：第 %d 列注废，反噬 %d 回合（每次 %d%% maxHP；换符号/净化可解）" % [
		col + 1, int(_params.get("backlash_turns", 2)), int(round(float(_params.get("backlash_pct", 0.03)) * 100.0))])


# ---------------------------------------------------------------------------
# 10 圣盾守关 L A H
# ---------------------------------------------------------------------------
func _sheng_dun(ctrl, _t: int, type: String) -> void:
	if type == "lock":
		var per: int = int(_params.get("per_stack", 10))
		ctrl.enemy_armor_max += per
		ctrl.enemy_armor += per
		var col: int = _declared_reel(ctrl)
		ctrl.request_lock(col)
		_empowered = true
		ctrl.hud._log("🛡 守关补甲 +%d（现 %d）并锁第 %d 列" % [per, int(ctrl.enemy_armor), col + 1])
		return
	if type == "attack" and _recovering:
		ctrl.hud._log("🛡 守关恢复窗：本拍不追加压力（破甲/输出窗口）")
		return
	if type == "heavy" and _empowered:
		_empowered = false
		var mult: float = float(_params.get("boost", 1.65))
		var hv: int = int(round(float(_heavy_value(ctrl)) * mult))
		_set_intent(ctrl, "heavy", hv)
		ctrl.hud._log("💢 守关强化重击 ×%s（%d）" % [mult, hv])


# ---------------------------------------------------------------------------
# 11 湮灭领主 H A A
# ---------------------------------------------------------------------------
func _yan_mie(ctrl, t: int, type: String) -> void:
	var idx: int = (t - 1) % 3
	if idx == 0 and type == "heavy":
		var cycle: int = int((t - 1) / 3)
		var step: float = float(_params.get("heavy_step", 0.1))
		var cap: float = float(_params.get("heavy_cap", 0.4))
		var raw_bonus: float = minf(cap, step * float(cycle))
		# P0-1：进入全域递增期后屏蔽原生重击 bonus，防止与无封顶递增叠乘。
		var bonus: float = raw_bonus if ctrl.enrage_level() <= 0 else 0.0
		var hv: int = int(round(float(_heavy_value(ctrl)) * (1.0 + bonus)))
		_set_intent(ctrl, "heavy", hv)
		_last_heavy_cycle = cycle
		var self_dmg: int = maxi(0, int(round(float(ctrl.enemy_hp_max) * float(_params.get("self_pct", 0.06)))))
		ctrl.enemy_self_damage_after = self_dmg
		_weak_next = true
		if bonus > 0.0:
			ctrl.hud._log("💥 湮灭重击 +%d%%（%d），行动后自损 %d" % [int(round(bonus * 100.0)), hv, self_dmg])
		else:
			ctrl.hud._log("💥 湮灭重击 %d（全域递增期屏蔽原生 +%d%% 加成），行动后自损 %d" % [
				hv, int(round(raw_bonus * 100.0)), self_dmg])
		return
	if idx == 1 and type == "attack" and _weak_next:
		_weak_next = false
		var weak: float = float(_params.get("weak_mult", 0.8))
		var av: int = int(round(float(ctrl.enemy_atk) * weak))
		_set_intent(ctrl, "attack", av)
		ctrl.hud._log("💨 湮灭虚弱拍：攻击 ×%s（%d），不追加干扰" % [weak, av])


# ---------------------------------------------------------------------------
# 12 终焉守望 A L H
# ---------------------------------------------------------------------------
func _zhong_yan(ctrl, t: int, type: String) -> void:
	var idx: int = (t - 1) % 3
	if idx == 0 and type == "attack":
		ctrl.apply_debuff("blind")
		ctrl.hud._log("🌫 终焉目盲：本拍只普通攻击（重击/夺轮被压制）")
		return
	if idx == 1 and type == "lock":
		var col: int = _declared_reel(ctrl)
		ctrl.request_lock(col)
		ctrl.hud._log("🔒 终焉锁轮：第 %d 列被锁定，下一拍重击" % (col + 1))
		return
	if idx == 2 and type == "heavy":
		var pierce: float = float(_params.get("heavy_pierce_pct", 0.2))
		ctrl.enemy_attack_pierce_pct = pierce
		ctrl.hud._log("🔒→💢 终焉收束：重击附加 %d%% 护盾穿透" % int(round(pierce * 100.0)))


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
func _declared_reel(ctrl) -> int:
	return int(ctrl.status_system.declared_reel())


func _heavy_value(ctrl) -> int:
	var sd: IntentData = ctrl.status_system.intent_def("heavy")
	var mult: float = float(sd.value_mult) if sd != null else 2.0
	return int(round(float(ctrl.enemy_atk) * mult))


func _set_intent(ctrl, id: String, value: int) -> void:
	var sd: IntentData = ctrl.status_system.intent_def(id)
	var out: Dictionary = {"data": sd, "type": id, "value": value}
	ctrl.enemy_intent = out


func recovery_window(_ctrl) -> bool:
	return _recovering
