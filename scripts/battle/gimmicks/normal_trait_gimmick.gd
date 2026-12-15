extends BossGimmick

# ============================================================================
# 普通怪早期特性模块（扫雷棋盘 Step 4，2026-11-11；Step 2 ACT1 12 只；Step 3 ACT2/ACT3 各 12 只）
# 规格：docs/全怪物个性机制设计与制作计划_2026-11-12.md §4 / §5 / §6、§10 Step 2–3
#
# 设计纪律：
# - 每只普通怪只配置 1 个 trait（gimmick_params.trait），不允许叠加多机制；
# - 触发点固定在「入场」「首次转轮前」「首次受击」「首次破甲」「周期」「HP 阈值」，玩家在动作前可读；
# - 不加锁血 / 强制复活 / 阶段变化 / 固定伤害上限；高爆发仍可 1–2 回合击杀；
# - 只改本房临时状态，不根据玩家 Build 动态调值；所有提示与计时确定性，不消耗 RNG；
# - 周期类统一用 turn_count % N == 0（首回合为 1），ACT2/ACT3 难度来自「不同的问题」而非更高数值。
#
# ACT1（W6 2026-12-06：机制循环落地；非攻击/周期拍全部由 intent_cycle 承载）
#   shell          入场/回补甲由 params.armor 决定；破甲只跳过下一次攻击；每 3 拍补甲  毒壳壁垒
#   ward_cycle     每 3 拍第 2 拍架 params.ward 甲；当拍未破则第 3 拍重击 ×1.5       辉光游侠
#   frost_open     首拍冻结 1 列；HP≤50% 后每 3 拍改双段（60%×2）           冰锋群蝠
#   break_skip     首次破甲：下一次行动失效                                 裂石像
#   rust_jam       首次受击：下一轮注废 1 列；此后由循环第 4 拍 J 承载        锈盲蝠
#   venom_cycle    每 3 拍第 3 拍攻击附带中毒 1 层                          腐化史莱姆
#   ember_heal     每回合首次受火伤回 params.heal；非火伤害后失衡 2 回合（承伤倍率可参数化） 余烬傀儡
#   frost_hit      每次受击 +1 霜（上限 5）；满 params.react_at 层本拍改重击并清霜             寒鳞蝠
#   spore          HP 首次 <50% / <25% 各放一次毒孢（玩家毒 +2，两档独立）    毒孢菌
# 重锤蛮兵 / 窃语咒师 / 暗影诡匠：无敌方 trait，机制完全由 intent_cycle 承载。
#
# ACT2（W7 2026-12-07：机制周期化；非攻击/周期拍由 intent_cycle 承载）
#   暮色蛮兵 / 炎锋群蝠 / 迷魂灯笼：无敌方 trait，机制完全由 intent_cycle 承载。
#   iron_stomach     每回合首次受击 +1 铁胃（上限 2）；满 2 层下一拍重击并清层   铁臂蛮兵
#   armor_regen      唯一破甲后 2 拍补回 10 甲（可循环，补甲拍仍攻击）          圣壳壁垒
#   break_heavy      每次破甲：本拍重击，随后补 8 甲（可循环）                  石壳壁垒
#   first_hit_poison 首次受击：玩家中毒 +1（每房一次）                         毒雾术士
#   blind_cycle      入场目盲 2 回合；此后每 4 拍短目盲 1 回合（只藏预览）      暗行游侠
#   mirror_cycle     每 3 拍第 2 拍夺盾：玩家盾 50%→自身甲；无盾则下回合伤害×0.7 迷面诡匠
#   backlash_triple  玩家每次三连：下拍反噬 1 回合（周期，不再只首次）          亵渎书吏
#   sacrifice_heavy  每 4 拍第 2 拍自损 4% maxHP 后重击                         暗影信徒
#   echo_half        每 3 拍第 3 拍以 50% 重复上一拍「直接攻击」；否则普通攻击   虚空低语者
#
# ACT3（W8 2026-12-07：机制周期化，周期拍由 intent_cycle 承载，trait 只改本拍数值/附效）
#   weak_self        每 3 拍第 1 拍自身攻击 ×0.5（不再给玩家挂虚弱）      辉铁蛮兵
#   heavy_pause      循环 H A；破甲后下一次重击延后 1 拍                   深渊蛮兵
#   burn_on_hit      有甲时每回合首次受击：玩家灼烧 +1                    熔壳壁垒
#   armor_periodic   每 4 拍第 1 拍补 10 甲；未破甲时重击 +2%/点（上限 +40%） 黑曜壁垒
#   frost_two_cycle  每 3 拍第 3 拍冻结 2 列                              霜语术士
#   pierce_heavy     每 3 拍第 3 拍重击附带 25% 穿透护盾                  圣辉游侠
#   double_poison    每 3 拍第 3 拍双段攻击，每段各附 1 层毒              毒针群蝠
#   drain_cycle      每 3 拍第 1 拍吸能 -2（当拍仍是直接攻击）            深渊诡匠
#   big_heavy_self   每 4 拍第 3 拍 250% 重击，之后自损 3%（不致死）      湮灭使徒
#   vulnerable_phase HP 首次 <40%：敌人易伤 2 回合；易伤期间攻击 +30%（一次） 坍缩星核
#   attune_value     每 3 拍第 3 拍宣告同调（宣告拍同时造成直接攻击）     裂界游魂
#   echo_full        每 4 拍第 4 拍完整重复上一拍直接攻击                 虚空回响
#
# 玩家 DoT（spore / double_poison / burn_on_hit）：
# 本脚本在玩家回合开始结算「每层 poison_base 点、每回合 -1 层」，
# 走 enemy_deal_damage 唯一闸口（护盾可挡、飘字/动画自动），清净药剂可清零。
# ============================================================================

const ICON := "✳"
const IntentDirector := preload("res://scripts/battle/intent_director.gd")

var _trait := ""
var _params: Dictionary = {}
var _done := false            # 一次性触发（首次受击 / 首次破甲 / 阈值）
var _ember_turn := -1
var _burn_turn := -1
var _poison_base := 2
var _burn_base := 2
var _regen_at := -1           # 圣壳壁垒：护甲补回的计划回合
var _paused := false          # 深渊蛮兵：破甲后暂停一次重击
var _delayed_heavy := false   # 深渊蛮兵：被延后的重击在下一个攻击拍兑现
var _ward_unbroken := false   # W6 辉光游侠：上一拍架盾后未被击破
var _imb_turn := -1           # W6 余烬傀儡：本回合已触发失衡
var _frost_react_turn := -1   # W6 寒鳞蝠：本回合已触发冰刺反击
var _spore_50 := false        # W6 毒孢菌：<50% 档
var _spore_25 := false        # W6 毒孢菌：<25% 档
# —— W7 ACT2 ——
var _iron_stacks := 0         # 铁臂蛮兵：铁胃层数（0..2）
var _iron_turn := -1          # 铁臂蛮兵：本回合已计过首次受击
var _iron_pending := false    # 铁臂蛮兵：满 2 层，下一拍转重击
var _frost_followup := false  # 霜语术士：冻结后的下一拍直接攻击追击


func on_room_start(ctrl) -> void:
	_trait = ""
	_done = false
	_params = {}
	_ember_turn = -1
	_burn_turn = -1
	_poison_base = 2
	_burn_base = 2
	_regen_at = -1
	_paused = false
	_delayed_heavy = false
	_ward_unbroken = false
	_imb_turn = -1
	_frost_react_turn = -1
	_spore_50 = false
	_spore_25 = false
	_iron_stacks = 0
	_iron_turn = -1
	_iron_pending = false
	_frost_followup = false
	var room: RoomData = ctrl.current_room
	if room != null:
		_params = room.gimmick_params
		_trait = String(_params.get("trait", ""))
	_poison_base = _int_param("poison_base", 2)
	_burn_base = _int_param("burn_base", 2)
	match _trait:
		"shell":
			var armor := _int_param("armor", 20)
			if armor > 0:
				ctrl.enemy_armor_max += armor
				ctrl.enemy_armor += armor
				ctrl.hud._log("🐚 %s：硬壳——入场即拥有 %d 护甲（破甲只跳过下一次攻击；每 3 拍补甲）" % [ctrl.enemy_name, armor])
		"frost_open":
			ctrl.hud._log("❄ %s：寒意先至——首回合冻结 1 列；HP≤50%% 后每 3 拍改为双段攻击" % ctrl.enemy_name)
		"ward_cycle":
			ctrl.hud._log("✨ %s：辉光架盾——每 3 拍第 2 拍获得 %d 甲；当拍未破则第 3 拍重击 ×1.5" % [ctrl.enemy_name, _int_param("ward", 12)])
		"break_skip":
			ctrl.hud._log("🪨 %s：裂壳——首次破甲后下一次行动失效（集中输出窗口）" % ctrl.enemy_name)
		"rust_jam":
			ctrl.hud._log("🦇 %s：锈蚀——首次受击后下一轮注废 1 列；此后随循环第 4 拍注废（不叠加）" % ctrl.enemy_name)
		"venom_cycle":
			ctrl.hud._log("🟢 %s：毒液——每 3 拍第 3 拍攻击附带中毒 %d 层（清净可解）" % [ctrl.enemy_name, _int_param("poison", 1)])
		"ember_heal":
			ctrl.enemy_vulnerable_taken_mult = _float_param("vulnerable_mult", 1.25)
			ctrl.hud._log("🔥 %s：余烬——每回合首次受到火系伤害会回复 %d HP；非火伤害使其失衡 2 回合（承伤 +%d%%）"
				% [ctrl.enemy_name, _int_param("heal", 6),
					int(round((_float_param("vulnerable_mult", 1.25) - 1.0) * 100.0))])
		"frost_hit":
			ctrl.hud._log("❄ %s：寒鳞——每次受击获得 1 层霜（上限 5）；满 %d 层本拍改为冰刺重击并清霜"
				% [ctrl.enemy_name, _int_param("react_at", 3)])
		"spore":
			ctrl.hud._log("🍄 %s：毒孢——HP 首次低于 %d%% / %d%% 时各使你中毒 %d 层（两档独立，清净可解）" % [
				ctrl.enemy_name, int(float(_params.get("hp", 0.5)) * 100.0), int(float(_params.get("hp2", 0.25)) * 100.0),
				_int_param("stacks", 2)])
		# —— ACT2（W7 2026-12-07）——
		"iron_stomach":
			ctrl.hud._log("🛡 %s：铁胃——每回合首次受击 +1 层（上限 2）；满 2 层下一拍重击并清层" % ctrl.enemy_name)
		"armor_regen":
			ctrl.hud._log("🏛 %s：圣壳——唯一破甲后 %d 拍补回 %d 护甲（可循环，补甲拍仍攻击）" % [
				ctrl.enemy_name, maxi(1, _int_param("delay", 2)), _int_param("armor", 10)])
		"break_heavy":
			ctrl.hud._log("🗿 %s：石壳——每次破甲本拍改为重击，随后补回 %d 护甲（可循环）" % [
				ctrl.enemy_name, _int_param("armor", 8)])
		"first_hit_poison":
			ctrl.hud._log("🌫 %s：毒雾——首次受击使你中毒 %d 层（清净可解）" % [
				ctrl.enemy_name, _int_param("poison", 1)])
		"blind_cycle":
			ctrl.hud._log("🕶 %s：暗行——入场目盲 %d 回合（只藏预览）；此后每 %d 拍短目盲 %d 回合" % [
				ctrl.enemy_name, _int_param("entry", 2), _int_param("period", 4), _int_param("turns", 1)])
			ctrl.apply_debuff("blind", maxi(1, _int_param("entry", 2)))
		"mirror_cycle":
			ctrl.hud._log("🎭 %s：迷面——每 3 拍第 2 拍夺盾（玩家盾 %d%%→自身甲；无盾则你下回合伤害×0.7）" % [
				ctrl.enemy_name, int(round(_float_param("steal_pct", 0.5) * 100.0))])
		"backlash_triple":
			ctrl.backlash_hp_pct = _float_param("hp_pct", 0.02)
			ctrl.hud._log("📜 %s：亵渎——你每次三连后，下一拍反噬 1 回合（周期生效；同符号代价 %d%% maxHP，不致死）" % [
				ctrl.enemy_name, int(round(_float_param("hp_pct", 0.02) * 100.0))])
		"sacrifice_heavy":
			ctrl.hud._log("🕯 %s：暗影信徒——每 4 拍第 2 拍自损 %d%% maxHP 后重击 ×%s（自损不致死）" % [
				ctrl.enemy_name, int(round(_float_param("self_pct", 0.04) * 100.0)),
				ElementCounter.fmt_mult(_float_param("heavy_mult", 1.0))])
		"echo_half":
			ctrl.hud._log("🌀 %s：虚空低语——每 3 拍第 3 拍以 %d%% 重复上一拍攻击；上一拍非攻击则普攻" % [
				ctrl.enemy_name, int(round(_float_param("echo_scale", 0.5) * 100.0))])
		# —— ACT3（W8 2026-12-07：周期拍由 intent_cycle 承载，trait 只负责本拍数值/附效）——
		"weak_self":
			ctrl.hud._log("💢 辉铁：每 3 拍第 1 拍自身攻击 ×%s（其余拍正常重击循环）" % ElementCounter.fmt_mult(_float_param("weak_mult", 0.5)))
		"heavy_pause":
			ctrl.hud._log("🔨 深渊蛮兵：循环重击/攻击交替；破甲会让下一次重击延后 1 拍")
		"burn_on_hit":
			ctrl.hud._log("🔥 熔壳：有护甲时每回合首次受击使你灼烧 +1（先破甲可避免）")
		"armor_periodic":
			ctrl.hud._log("⬛ 黑曜：每 4 拍第 1 拍补 10 甲；当前护甲每点使重击 +2%%（上限 +%d%%）" % int(round(_float_param("armor_cap", 0.4) * 100.0)))
		"frost_two_cycle":
			if _float_param("followup_mult", 1.0) > 1.0:
				ctrl.hud._log("❄ 霜语：每 3 拍第 3 拍冻结 2 列；下一拍直接攻击 ×%s（清净可当回合解除）" % ElementCounter.fmt_mult(_float_param("followup_mult", 1.0)))
			else:
				ctrl.hud._log("❄ 霜语：每 3 拍第 3 拍冻结 2 列（清净可当回合解除）")
		"pierce_heavy":
			ctrl.hud._log("✨ 圣辉：每 3 拍第 3 拍重击，其中 %d%% 伤害穿透护盾" % int(round(_float_param("pierce_pct", 0.25) * 100.0)))
		"double_poison":
			ctrl.hud._log("🧪 毒针：每 3 拍第 3 拍双段攻击，每段各附 1 层毒（清净可解）")
		"drain_cycle":
			ctrl.hud._log("🔋 深渊诡匠：每 3 拍第 1 拍吸能 -%d（当拍仍是直接攻击）" % _int_param("drain_amount", 2))
		"big_heavy_self":
			ctrl.hud._log("💥 湮灭使徒：每 4 拍第 3 拍 250%% 重击，之后自损 3%%（重击后是窗口）")
		"vulnerable_phase":
			ctrl.hud._log("🩸 坍缩星核：HP 首次低于 %d%% 时易伤 2 回合，易伤期间攻击 +%d%%（只触发一次）" % [int(round(_float_param("hp", 0.4) * 100.0)), int(round((_float_param("atk_boost", 1.3) - 1.0) * 100.0))])
		"attune_value":
			ctrl.hud._log("🎼 裂界游魂：每 3 拍第 3 拍宣告同调（宣告拍同时造成一次直接攻击）")
		"echo_full":
			ctrl.hud._log("🌀 虚空回响：每 4 拍第 4 拍完整重复上一拍直接攻击；上一拍非攻击则普攻")


func on_turn_begin(ctrl) -> void:
	if _trait == "":
		return
	# 行动失效的拍：意图显示「无行动」，避免 HUD 预告一次不会发生的攻击（裂石像 / 毒壳壁垒）。
	# 只改展示；后续与攻击无关的周期（补甲等）照常处理。
	if int(ctrl.enemy_stunned) > 0:
		ctrl.enemy_intent = {"data": null, "type": "none", "value": 0}
		ctrl.hud._log("🪨 %s：行动失效——本拍不攻击（输出窗口）" % String(ctrl.enemy_name))
	# 玩家 DoT：每回合开始结算一次（护盾可挡），每回合 -1 层；清净可提前清零。
	if _trait == "spore" or _trait == "double_poison":
		_tick_player_poison(ctrl)
	if _trait == "burn_on_hit":
		_tick_player_burn(ctrl)
	# 圣壳壁垒：计划回合补甲（与时序无关，先处理；W7 可循环，补甲拍仍攻击）
	if _trait == "armor_regen" and _regen_at >= 0 and int(ctrl.turn_count) >= _regen_at:
		_regen_at = -1
		var amt := _int_param("armor", 10)
		ctrl.enemy_armor += amt
		ctrl.enemy_armor_max = maxi(int(ctrl.enemy_armor_max), int(ctrl.enemy_armor))
		ctrl.hud._log("🏛 %s：圣壳回补——获得 %d 护甲（现 %d，可再次破甲循环）" % [
			ctrl.enemy_name, amt, int(ctrl.enemy_armor)])
	# —— W6 ACT1：周期机制（与一次性 _done 解耦）——
	_shell_rearm(ctrl)
	_ward_turn(ctrl)
	_frost_open_turn(ctrl)
	_venom_turn(ctrl)
	_vulnerable_boost(ctrl)
	if _done:
		return
	match _trait:
		# —— ACT2 周期（W7 2026-12-07）——
		"iron_stomach":
			if _iron_pending:
				_iron_pending = false
				_iron_stacks = 0
				_set_heavy(ctrl, "🛡 %s：铁胃满层——下一拍重击（层数已清）" % ctrl.enemy_name)
		"blind_cycle":
			if _every(ctrl, maxi(1, _int_param("period", 4))):
				var bt := maxi(1, _int_param("turns", 1))
				ctrl.apply_debuff("blind", bt)
				ctrl.hud._log("🕶 %s：暗行——短目盲 %d 回合（只藏预览，当前格仍可见）" % [ctrl.enemy_name, bt])
		"sacrifice_heavy":
			if int(ctrl.turn_count) % 4 == 2:
				var loss := maxi(1, int(round(float(ctrl.enemy_hp_max) * _float_param("self_pct", 0.04))))
				# W5/C2 审计：自损必须走唯一出口（钳 1 HP、不吃甲、不判胜），禁止直写 enemy_hp。
				var lost: int = ctrl.enemy_self_damage(loss, "献祭")
				ctrl.hud._log("🕯 %s：献祭——自损 %d HP（剩余 %d），本拍重击" % [ctrl.enemy_name, lost, int(ctrl.enemy_hp)])
				_set_heavy(ctrl, "🕯 %s：献祭后的重击" % ctrl.enemy_name, 0.0, 0.0,
					_float_param("heavy_mult", 1.0))
		"echo_half":
			if _every(ctrl, 3):
				_echo(ctrl, _float_param("echo_scale", 0.5),
					"🌀 %s：虚空低语——重复上一拍攻击（%d%%）" % [
						ctrl.enemy_name, int(round(_float_param("echo_scale", 0.5) * 100.0))])
		# —— ACT3 周期（W8：周期拍由 intent_cycle 承载，trait 只改本拍数值/附效）——
		"weak_self":
			if int(ctrl.turn_count) % 3 == 1 and String(ctrl.enemy_intent.get("type", "")) == "attack":
				var wm := _float_param("weak_mult", 0.5)
				var wv := maxi(1, int(round(float(int(ctrl.enemy_intent.get("value", ctrl.enemy_atk))) * wm)))
				ctrl.enemy_intent["value"] = wv
				ctrl.hud._log("💢 辉铁：首拍自弱——本次攻击 ×%s（%d）" % [ElementCounter.fmt_mult(wm), wv])
		"heavy_pause":
			var hp_t := String(ctrl.enemy_intent.get("type", ""))
			if hp_t == "heavy" and _paused:
				_paused = false
				_delayed_heavy = true
				_set_attack(ctrl, "🔨 深渊蛮兵：破甲未愈——本次重击延后 1 拍，本拍普通攻击")
			elif _delayed_heavy:
				if hp_t == "attack":
					_delayed_heavy = false
					_set_heavy(ctrl, "🔨 深渊蛮兵：延后的重击在本拍兑现")
				elif hp_t == "heavy":
					_delayed_heavy = false
		"armor_periodic":
			# 未破甲时重击吃剩余护甲加成：+2%/点，上限由 armor_cap 参数控制（默认 +40%）。
			if String(ctrl.enemy_intent.get("type", "")) == "heavy" and int(ctrl.enemy_armor) > 0:
				var bonus := minf(_float_param("armor_cap", 0.4), float(int(ctrl.enemy_armor)) * 0.02)
				var hv0 := int(ctrl.enemy_intent.get("value", 0))
				var hv := maxi(1, int(round(float(hv0) * (1.0 + bonus))))
				ctrl.enemy_intent["value"] = hv
				ctrl.hud._log("⬛ 黑曜：当前护甲强化重击 +%d%%（%d → %d）" % [int(round(bonus * 100.0)), hv0, hv])
			# 每 4 拍第 1 拍补 10 甲（首拍不叠加，入场甲由 RoomData.armor 提供）。
			if int(ctrl.turn_count) > 1 and int(ctrl.turn_count) % 4 == 1:
				var amt2 := _int_param("armor", 10)
				ctrl.enemy_armor_max += amt2
				ctrl.enemy_armor += amt2
				ctrl.hud._log("⬛ 黑曜回补：获得 %d 护甲（现 %d）" % [amt2, int(ctrl.enemy_armor)])
		"frost_two_cycle":
			if _frost_followup:
				_frost_followup = false
				var fm := _float_param("followup_mult", 1.0)
				if fm > 1.0 and String(ctrl.enemy_intent.get("type", "")) in IntentDirector.DIRECT_TYPES:
					var fv0 := int(ctrl.enemy_intent.get("value", 0))
					var fv := maxi(1, int(round(float(fv0) * fm)))
					ctrl.enemy_intent["value"] = fv
					ctrl.hud._log("❄ 霜语追击：下一拍直接攻击 ×%s（%d → %d）" % [ElementCounter.fmt_mult(fm), fv0, fv])
			if _every(ctrl, 3):
				ctrl.player_frost = maxi(int(ctrl.player_frost), 2)
				_frost_followup = true
				ctrl.hud._log("❄ 霜语：冻结 2 列（本轮无法转动冻结列）")
		"pierce_heavy":
			if _every(ctrl, 3) and String(ctrl.enemy_intent.get("type", "")) == "heavy":
				var pp := clampf(_float_param("pierce_pct", 0.25), 0.0, 1.0)
				ctrl.enemy_attack_pierce_pct = pp
				ctrl.hud._log("✨ 圣辉重击：%d%% 伤害穿透护盾（%d）" % [int(round(pp * 100.0)), int(ctrl.enemy_intent.get("value", 0))])
		"double_poison":
			if _every(ctrl, 3) and String(ctrl.enemy_intent.get("type", "")) == "double":
				ctrl.enemy_attack_poison = 1
				ctrl.hud._log("🧪 毒针：双段各附 1 层毒")
		"drain_cycle":
			if int(ctrl.turn_count) > 1 and int(ctrl.turn_count) % 3 == 1:
				ctrl.apply_debuff("drain", -1, 1, {"amount": maxi(0, _int_param("drain_amount", 2))})
		"big_heavy_self":
			if int(ctrl.turn_count) % 4 == 3 and String(ctrl.enemy_intent.get("type", "")) == "heavy":
				var bh := maxi(1, int(round(float(ctrl.enemy_atk) * 2.5)))
				ctrl.enemy_intent["value"] = bh
				ctrl.enemy_self_damage_after = maxi(1, int(round(float(ctrl.enemy_hp_max) * _float_param("self_pct", 0.03))))
				ctrl.hud._log("💥 湮灭重击（250%%）：%d，行动后自损 %d" % [bh, int(ctrl.enemy_self_damage_after)])
		"attune_value":
			# W4：同调宣告拍同时是直接攻击；循环给 attune 的 value 为 0，这里补上预告值。
			if String(ctrl.enemy_intent.get("type", "")) == "attune":
				ctrl.enemy_intent["value"] = int(ctrl.enemy_atk)
				ctrl.hud._log("🎼 裂界宣告同调：本拍同时造成 %d 直接伤害" % int(ctrl.enemy_atk))
		"echo_full":
			if _every(ctrl, 4):
				_echo(ctrl, 1.0, "🌀 虚空回响：完整重复上一行动")
	# 阶段 2：目盲期攻击加价——只改本拍预告值，仍走同一伤害闸口。
	_blind_attack_boost(ctrl)


# 暗行游侠：目盲生效期间，直接攻击 ×params.blind_atk_mult（默认 1.25）。
# 目盲只藏预览，不加额外 RNG；本函数只改数值，不新增意图。
func _blind_attack_boost(ctrl) -> void:
	if _trait != "blind_cycle" or ctrl.debuffs == null or not ctrl.debuffs.has("blind"):
		return
	if not (String(ctrl.enemy_intent.get("type", "")) in IntentDirector.DIRECT_TYPES):
		return
	var mult := maxf(1.0, _float_param("blind_atk_mult", 1.25))
	if is_equal_approx(mult, 1.0):
		return
	var v0 := int(ctrl.enemy_intent.get("value", 0))
	var v := maxi(1, int(round(float(v0) * mult)))
	ctrl.enemy_intent["value"] = v
	ctrl.hud._log("🕶 %s：目盲期攻击 ×%s（%d → %d）" % [
		ctrl.enemy_name, ElementCounter.fmt_mult(mult), v0, v])


# —— W6 ACT1 周期机制 ——
# 毒壳壁垒：每 3 拍补甲至 params.armor（与意图循环 A A H 的第 3 拍对齐，补甲拍仍攻击）。
func _shell_rearm(ctrl) -> void:
	if _trait != "shell" or not _every(ctrl, 3):
		return
	var cap := _int_param("armor", 20)
	if int(ctrl.enemy_armor) >= cap:
		return
	ctrl.enemy_armor = cap
	ctrl.enemy_armor_max = maxi(int(ctrl.enemy_armor_max), cap)
	ctrl.hud._log("🐚 %s：硬壳回补——护甲补至 %d（补甲拍仍攻击）" % [ctrl.enemy_name, cap])


# 辉光游侠：循环第 2 拍架盾 12；第 3 拍开场读取「上一拍结算后是否仍未破」。
func _ward_turn(ctrl) -> void:
	if _trait != "ward_cycle":
		return
	var beat := int(ctrl.turn_count) % 3
	if beat == 2:
		var ward := _int_param("ward", 12)
		if int(ctrl.enemy_armor) < ward:
			ctrl.enemy_armor = ward
		ctrl.enemy_armor_max = maxi(int(ctrl.enemy_armor_max), int(ctrl.enemy_armor))
		_ward_unbroken = false   # 当拍结算后（on_turn_resolved）再判定
		ctrl.hud._log("✨ %s：辉光架盾——获得 %d 甲（当拍未破则下拍重击 ×1.5）" % [ctrl.enemy_name, ward])
	elif beat == 0 and _ward_unbroken:
		_ward_unbroken = false
		_set_heavy(ctrl, "✨ %s：护盾未破——冰晶重击 ×1.5" % ctrl.enemy_name, 0.0, 3.0)


# W6 辉光游侠：架盾拍的结算后判定——护甲仍有盈余 = 当拍未破（破甲/穿透可打断）。
func on_turn_resolved(ctrl) -> void:
	if _trait == "ward_cycle" and int(ctrl.turn_count) % 3 == 2:
		_ward_unbroken = int(ctrl.enemy_armor) > 0
		if _ward_unbroken:
			ctrl.hud._log("✨ %s：辉光护盾未被击破——下拍重击 ×1.5（破甲可打断）" % ctrl.enemy_name)
	if _trait == "mirror_cycle" and int(ctrl.turn_count) % 3 == 2:
		_mirror_steal(ctrl)


# 冰锋群蝠：首拍冻结 1 列；HP≤50% 后每 3 拍改 double（60%×2）。
func _frost_open_turn(ctrl) -> void:
	if _trait != "frost_open":
		return
	if not _done:
		_done = true
		ctrl.player_frost = maxi(int(ctrl.player_frost), 1)
		return
	if int(ctrl.turn_count) % 3 != 0:
		return
	if float(ctrl.enemy_hp) / float(maxi(1, int(ctrl.enemy_hp_max))) > 0.5:
		return
	_set_double_intent(ctrl, "❄ %s：冰锋暴走——HP≤50%%，本拍改为双段攻击（60%%×2）" % ctrl.enemy_name)


# 腐化史莱姆：循环第 3 拍为毒液攻击（伤害 + 玩家毒 +1）。
func _venom_turn(ctrl) -> void:
	if _trait != "venom_cycle" or int(ctrl.turn_count) % 3 != 0:
		return
	var add := maxi(1, _int_param("poison", 1))
	ctrl.enemy_attack_poison = add
	ctrl.hud._log("🟢 %s：毒液——本拍攻击附带中毒 %d 层（可清净）" % [ctrl.enemy_name, add])


func on_damaged(ctrl, dmg: int) -> void:
	if _trait == "" or dmg <= 0:
		return
	match _trait:
		"rust_jam":
			if _done:
				return
			_done = true
			# 保流（W0 §10）：旧实现此处无条件抽一次 randi()%REELS；保留抽样，列号改用宣告期确定性列。
			var _stream_keep: int = randi() % DuelController.REELS
			if int(ctrl.turn_count) % 4 == 0:
				# 与循环第 4 拍的 J 同拍：合并为一次，不叠两次。
				ctrl.hud._log("🦇 %s：锈蚀——本拍与循环注废对齐，合并为一次（不叠加）" % ctrl.enemy_name)
				return
			ctrl.request_jam(ctrl.status_system.declared_reel())
			ctrl.hud._log("🦇 %s：锈蚀——下一轮第 %d 列被注废（净化可解）" % [ctrl.enemy_name, ctrl.pending_jam_reel + 1])
		"ember_heal":
			# ① 火伤回血（每回合首次，不变）
			if _ember_turn != int(ctrl.turn_count) and ctrl.turn_damage_elems.has("fire"):
				_ember_turn = int(ctrl.turn_count)
				var heal := _int_param("heal", 6)
				var before: int = int(ctrl.enemy_hp)
				ctrl.enemy_hp = mini(int(ctrl.enemy_hp_max), before + heal)
				var gained: int = int(ctrl.enemy_hp) - before
				if gained > 0:
					ctrl.hud._popup("🔥+%d" % gained, Palette.POP_HEAL, ctrl.hud._enemy_sprite_anchor())
					ctrl.hud._log("🔥 %s：余烬——火系伤害被吸收，回复 %d HP（每回合一次）" % [ctrl.enemy_name, gained])
				else:
					ctrl.hud._log("🔥 %s：余烬——火系伤害被吸收，但已满血（每回合一次）" % ctrl.enemy_name)
			# ② W6：非火伤害后失衡 2 回合（承伤 +25%，口径复用玩家侧 vulnerable）
			if _imb_turn != int(ctrl.turn_count) and bool(ctrl.turn_damage_non_fire):
				_imb_turn = int(ctrl.turn_count)
				ctrl.enemy_vulnerable_turns = 2
				ctrl.hud._log("🔥 %s：余烬失衡——非火伤害使傀儡失衡 2 回合（承伤 +%d%%，集中输出）"
					% [ctrl.enemy_name, int(round((float(ctrl.enemy_vulnerable_taken_mult) - 1.0) * 100.0))])
		"frost_hit":
			# 阶段 1：每次受击 +1 霜（上限 5）；满 react_at 层（阶段 0 默认 4，新配表 3）→ 本拍改重击并清霜（每回合一次）。
			if int(ctrl.enemy_status.get("frost", 0)) < 5:
				ctrl.add_enemy_status("frost", 1)
			var now := int(ctrl.enemy_status.get("frost", 0))
			var react_at := _int_param("react_at", 4)
			if now >= react_at and _frost_react_turn != int(ctrl.turn_count):
				_frost_react_turn = int(ctrl.turn_count)
				ctrl.enemy_status.erase("frost")
				ctrl.enemy_status_pending.erase("frost")
				_set_heavy(ctrl, "❄ %s：冰刺反击——霜满 %d 层，本拍改为重击并清霜" % [ctrl.enemy_name, react_at], 0.0, 2.0)
			else:
				ctrl.hud._log("❄ %s：寒鳞——自身获得霜（现 %d 层，上限 5）" % [ctrl.enemy_name, now])
		"spore":
			# W6：两档独立阈值——首次 <50% 与首次 <25% 各放一次毒孢（同一击跨两档则各放一次）。
			var ratio := float(ctrl.enemy_hp) / float(maxi(1, int(ctrl.enemy_hp_max)))
			var add2 := maxi(1, _int_param("stacks", 2))
			if not _spore_50 and ratio < float(_params.get("hp", 0.5)):
				_spore_50 = true
				ctrl.player_status["poison"] = int(ctrl.player_status.get("poison", 0)) + add2
				ctrl.hud._log("🍄 %s：毒孢爆裂（50%%）——你中毒 %d 层（现 %d 层，清净可解）" % [ctrl.enemy_name, add2, int(ctrl.player_status.get("poison", 0))])
			if not _spore_25 and ratio < float(_params.get("hp2", 0.25)):
				_spore_25 = true
				ctrl.player_status["poison"] = int(ctrl.player_status.get("poison", 0)) + add2
				ctrl.hud._log("🍄 %s：毒孢爆裂（25%%）——你中毒 %d 层（现 %d 层，清净可解）" % [ctrl.enemy_name, add2, int(ctrl.player_status.get("poison", 0))])
		# —— ACT2（W7 2026-12-07）——
		"iron_stomach":
			# 每回合只计一次首次受击；满 2 层只挂 pending，由下一拍 on_turn_begin 转重击（不与本拍抢拍）。
			if _iron_turn == int(ctrl.turn_count):
				return
			_iron_turn = int(ctrl.turn_count)
			_iron_stacks = mini(2, _iron_stacks + 1)
			if _iron_stacks >= 2:
				_iron_pending = true
				ctrl.hud._log("🛡 %s：铁胃已满——下一拍将转为重击（本拍不抢拍）" % ctrl.enemy_name)
			else:
				ctrl.hud._log("🛡 %s：铁胃 +1（%d/2）" % [ctrl.enemy_name, _iron_stacks])
		"first_hit_poison":
			if _done:
				return
			_done = true
			var add := maxi(1, _int_param("poison", 1))
			ctrl.player_status["poison"] = int(ctrl.player_status.get("poison", 0)) + add
			ctrl.hud._log("🌫 %s：毒雾——你中毒 %d 层（现 %d 层，清净可解）" % [
				ctrl.enemy_name, add, int(ctrl.player_status.get("poison", 0))])
		# —— ACT3 ——
		"burn_on_hit":
			if _burn_turn == int(ctrl.turn_count):
				return
			if int(ctrl.enemy_armor) <= 0:
				return
			_burn_turn = int(ctrl.turn_count)
			ctrl.player_status["burn"] = int(ctrl.player_status.get("burn", 0)) + 1
			ctrl.hud._log("🔥 熔壳：你被灼烧 +1 层（现 %d 层；破甲后不再触发）" % int(ctrl.player_status.get("burn", 0)))
		"vulnerable_phase":
			if _done:
				return
			if float(ctrl.enemy_hp) / float(maxi(1, int(ctrl.enemy_hp_max))) > _float_param("hp", 0.4):
				return
			_done = true
			# W8：易伤挂在敌人侧（承伤 +25%），HUD 走既有「🩸失衡×N」行，不新增窗口。
			ctrl.enemy_vulnerable_turns = 2
			ctrl.hud._log("🩸 坍缩：核心进入易伤 2 回合（承伤 +25%%）；下一拍攻击 +%d%%" % int(round((_float_param("atk_boost", 1.3) - 1.0) * 100.0)))


# W8 坍缩星核：易伤窗口内攻击加成（参数 atk_boost，默认 +30%）。
func _vulnerable_boost(ctrl) -> void:
	if _trait != "vulnerable_phase":
		return
	if int(ctrl.enemy_vulnerable_turns) <= 0:
		return
	var t := String(ctrl.enemy_intent.get("type", ""))
	if not (t in IntentDirector.DIRECT_TYPES):
		return
	var bm := maxf(1.0, _float_param("atk_boost", 1.3))
	var v0 := int(ctrl.enemy_intent.get("value", 0))
	var v := maxi(1, int(round(float(v0) * bm)))
	ctrl.enemy_intent["value"] = v
	ctrl.hud._log("🩸 坍缩易伤：本拍攻击 +%d%%（%d → %d）" % [int(round((bm - 1.0) * 100.0)), v0, v])


func on_armor_break(ctrl) -> void:
	match _trait:
		"shell":
			# 阶段 1：stun 默认 2 保留旧「本拍+下拍」行为；新配表写 1 即只跳过下一次攻击。
			var stun := maxi(1, _int_param("stun", 2))
			ctrl.enemy_stunned = maxi(int(ctrl.enemy_stunned), stun)
			ctrl.enemy_intent = {"data": null, "type": "none", "value": 0}
			ctrl.hud._log("🐚 %s：硬壳崩解——跳过下一次攻击（%d 拍输出窗口）" % [ctrl.enemy_name, stun])
		"break_skip":
			if _done:
				return
			_done = true
			# 「下一回合不攻击」= 本次玩家结算后的敌人行动失效；清掉意图显示，避免玩家以为还会挨打。
			ctrl.enemy_stunned = maxi(int(ctrl.enemy_stunned), 1)
			ctrl.enemy_intent = {"data": null, "type": "none", "value": 0}
			ctrl.hud._log("🪨 %s：裂石像崩解——下一次行动失效（本次是输出窗口）" % ctrl.enemy_name)
		"armor_regen":
			# W7：不再一次性。每次破甲都重新排期；补甲拍仍按循环攻击。
			_regen_at = int(ctrl.turn_count) + maxi(1, _int_param("delay", 2))
			ctrl.hud._log("🏛 %s：圣壳破损——%d 拍后补回 %d 护甲（可循环）" % [
				ctrl.enemy_name, maxi(1, _int_param("delay", 2)), _int_param("armor", 10)])
		"break_heavy":
			# W7：每次破壳都生效；本拍改重击，随后补回固定护甲，进入下一护甲周期。
			_set_heavy(ctrl, "🗿 %s：石壳碎壳——本拍改为重击" % ctrl.enemy_name)
			var amt := _int_param("armor", 8)
			ctrl.enemy_armor += amt
			ctrl.enemy_armor_max = maxi(int(ctrl.enemy_armor_max), int(ctrl.enemy_armor))
			ctrl.hud._log("🗿 %s：碎壳后补回 %d 护甲（现 %d，可循环）" % [ctrl.enemy_name, amt, int(ctrl.enemy_armor)])
		"heavy_pause":
			_paused = true
			ctrl.hud._log("🔨 深渊蛮兵：护甲被破，下一次重击延后一轮")


func on_special_triple(ctrl) -> void:
	# W7：亵渎书吏改为周期——玩家每次三连都触发；反噬只持续 1 回合，重复触发为刷新。
	if _trait == "backlash_triple":
		ctrl.apply_debuff("backlash", 1)
		ctrl.hud._log("📜 %s：亵渎——下一拍反噬生效（连续同符号会受代价，换符号立即结束）" % ctrl.enemy_name)


# —— 行动改写 ——
func _set_heavy(ctrl, msg: String, pierce := 0.0, mult_override := 0.0, mult_scale := 1.0) -> void:
	var sd: IntentData = ctrl.status_system.intent_def("heavy")
	var mult: float = mult_override
	if mult <= 0.0:
		mult = sd.value_mult if sd != null else 2.0
	mult *= maxf(0.1, mult_scale)
	var v: int = int(round(float(ctrl.enemy_atk) * mult))
	ctrl.enemy_intent = {"data": sd, "type": "heavy", "value": v}
	if pierce > 0.0:
		ctrl.enemy_attack_pierce_pct = pierce
	ctrl.hud._log("%s（%d）" % [msg, v])


# 双段攻击：主段 + 追加段，各为 60%（可由 mult 参数覆盖）；poison_per_hit > 0 时两段各附毒。


# W6/R1：真正的 double 意图（单段 60%，执行层由 enemy_system._do_double 结算两段）。
func _set_double_intent(ctrl, msg := "") -> void:
	var sd: IntentData = ctrl.status_system.intent_def("double")
	var dmult := 0.6
	if ctrl.current_room != null:
		dmult = clampf(float(ctrl.current_room.double_hit_mult), 0.1, 2.0)
	var v: int = maxi(1, int(round(float(ctrl.enemy_atk) * dmult)))
	ctrl.enemy_intent = {"data": sd, "type": "double", "value": v}
	if msg != "":
		ctrl.hud._log("%s（两段各 %d）" % [msg, v])


func _echo(ctrl, scale: float, msg: String) -> void:
	var last: Dictionary = ctrl.last_enemy_intent
	var t := String(last.get("type", ""))
	# W7 §4-H：只复制直接攻击（attack/heavy/double）；上一拍是干扰/空意图则退化为普通攻击。
	if not (t in IntentDirector.DIRECT_TYPES):
		_set_attack(ctrl, "%s：上一拍非攻击——改为普通攻击" % msg)
		return
	var it: Dictionary = last.duplicate(true)
	it["value"] = maxi(1, int(round(float(last.get("value", ctrl.enemy_atk)) * scale)))
	ctrl.enemy_intent = it
	ctrl.hud._log("%s（%s %d）" % [msg, t, int(it.get("value", 0))])


# W7：普通攻击意图（虚空低语者复制退化 / 通用兜底）。
func _set_attack(ctrl, msg: String) -> void:
	var sd: IntentData = ctrl.status_system.intent_def("attack")
	var v: int = int(ctrl.enemy_atk)
	ctrl.enemy_intent = {"data": sd, "type": "attack", "value": v}
	ctrl.hud._log("%s（%d）" % [msg, v])


func _every(ctrl, n: int) -> bool:
	return int(ctrl.turn_count) % maxi(1, n) == 0


# —— 迷面诡匠：镜面夺盾 ——
# 原实现是「三列符号位序平移一位」，但对玩家没有任何影响，原因有三：
#   1. 触发点在 on_damaged，此时本回合伤害/牌型/三连全部算完，改 grid 无效；
#   2. 停位是 randi() % strip_len 均匀随机，旋转符号带后分布不变（恒等变换）；
#   3. 最根本：本作判定全部基于 counts（有哪些符号、各几个），不看「在第几列」，
#      所以三列的任意排列对三连/同族连线/克制都等价。
# 改为有真实后果的效果：夺走玩家当前护盾的一半转为自身护甲；
# 无盾时兜底为「玩家下回合伤害 ×MIRROR_DMG_DOWN」，保证任何情况下都不是空操作。
const MIRROR_STEAL_PCT := 0.5
const MIRROR_DMG_DOWN := 0.7


func _mirror_steal(ctrl) -> void:
	var sh: int = int(round(float(ctrl.player_shield)))
	var pct := clampf(_float_param("steal_pct", MIRROR_STEAL_PCT), 0.0, 1.0)
	if sh > 0:
		var steal: int = maxi(1, int(round(float(sh) * pct)))
		ctrl.player_shield = maxi(0, sh - steal)
		ctrl.enemy_armor += steal
		ctrl.hud._log("🎭 %s：迷面夺盾——夺走你 %d 点护盾转为自身护甲（你剩 %d）" % [
			ctrl.enemy_name, steal, ctrl.player_shield])
	else:
		ctrl.mirror_dmg_mult = MIRROR_DMG_DOWN
		ctrl.hud._log("🎭 %s：迷面夺盾——无盾可夺，你下回合伤害 ×%s" % [
			ctrl.enemy_name, ElementCounter.fmt_mult(MIRROR_DMG_DOWN)])


func _tick_player_poison(ctrl) -> void:
	var stacks: int = int(ctrl.player_status.get("poison", 0))
	if stacks <= 0:
		return
	var dmg: int = stacks * maxi(1, _poison_base)
	ctrl.combat.enemy_deal_damage(dmg, "dot", "☣ 中毒")   # 唯一闸口：护盾可挡、飘字/日志（DoT 不播攻击演出）
	ctrl.hud._log("☣ 中毒：%d 层造成 %d 伤害（每回合 -1 层，清净可解）" % [stacks, dmg])
	ctrl.player_status["poison"] = maxi(0, stacks - 1)


func _tick_player_burn(ctrl) -> void:
	var stacks: int = int(ctrl.player_status.get("burn", 0))
	if stacks <= 0:
		return
	var dmg: int = stacks * maxi(1, _burn_base)
	ctrl.combat.enemy_deal_damage(dmg, "dot", "🔥 灼烧")
	ctrl.hud._log("🔥 灼烧：%d 层造成 %d 伤害（每回合 -1 层，清净可解）" % [stacks, dmg])
	ctrl.player_status["burn"] = maxi(0, stacks - 1)


func _int_param(key: String, def: int) -> int:
	return int(_params.get(key, def))


func _float_param(key: String, def: float) -> float:
	return float(_params.get(key, def))
