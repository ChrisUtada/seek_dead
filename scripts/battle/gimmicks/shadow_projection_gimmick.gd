extends BossGimmick

const ICON := "🌘"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 三形态立绘（纯展示层，与阶段状态同步）：
#   躯体与焦虑（P1）= 房间默认 art（idle_01_hd）；深渊与创伤的镜像（P2）= mirror_hd；终极和解（P3）= peace_hd。
const ART_BODY = preload("res://assets/characters/hero_shadow/idle_01_hd.png")
const ART_MIRROR = preload("res://assets/characters/hero_shadow/mirror_hd.png")
const ART_PEACE = preload("res://assets/characters/hero_shadow/peace_hd.png")
const ART_SCALE := 2.5
# W4（2026-12-06）：三连判定单一真源（无 class_name，preload 取用）
const TripleRule = preload("res://scripts/battle/triple_rule.gd")
const P2_INTENTS := [
	preload("res://resources/intents/attack.tres"),
	preload("res://resources/intents/heavy.tres"),
	preload("res://resources/intents/chaos.tres"),
]

# 真·最终 BOSS·勇者的阴影「万象投影」（shadow_projection，2026-08-10 定稿，草案原型 §12 荣格阴影）：
# P1 躯体与焦虑的投影（HP 100%→66%）：每 projection_every 回合随机复刻前 8 个 BOSS 机制之一——
#   gimmick 实例复用（实例化既有 gimmick 脚本调其 on_turn_begin，BossGimmick 统一签名，零复制代码；
#   不调 on_room_start——房级副作用（剥护符/重置 boss_trash）不触发）。
# P2 深渊与创伤的镜像（HP<66% 一次性）：投影池追加 Act3 机制（abyss_erosion 注废/split_ego 人格切换）
#   + 每回合镜像玩家停轮符号（boss_atk_mult ×（1 + base×mirror_base_per））+ 意图 attack 40/heavy 30/chaos 30。
# P3 终极和解（HP<20% 一次性，非暴力）：enemy_hp 锁 1（无法击杀）+ 放下武器（和平 none 意图，
#   不攻击/不施加强控制/不追加攻击与干扰）——不再投影/镜像。
#   和解条件（阶段 6 / 方案 §9）：有效三连 / 治疗符号 / 恢复·净化消耗品（heal_potion / purify_potion）。
# 组合型新解法规范豁免：真·最终 = 复刻验收（前 11 个 BOSS 全部组合型新解法之和），不新增内容（2026-08-10 拍板）。
# T24 参数化：projection_every/mirror_base_per/phase2_hp_ratio/phase3_hp_ratio 读 gimmick_params。
# 单侧性纪律：只操作本 BOSS 的 enemy_hp/enemy_intent/boss_atk_mult（敌人侧），复刻机制由既有 gimmick 自管。
#
# W11b F1（2026-12-08，§9.5 / F0 0-A·0-B·0-I）：
#   · 阶段随机袋：P1 八项 / P2 十项；抽完重装；同投影不连续且两次相同之间至少隔一个其他投影。
#   · 专用随机流：seed = ctrl.shop_run_seed ^ 0x5EED；投影抽取/锁列/重装零全局 RNG。
#   · 提前一回合：第 T-1 拍抽并公开预告，第 T 拍生效；玩家在 SPIN 前就能读到名称/图标/一句话。
#   · 兼容检查（0-C / 0-I I-1）：已有同调/混乱时禁抽一切会写 pending_*/auto_stop 的投影；
#     不兼容 → 放袋底 + 本拍普通攻击，不反复重抽、不额外消耗随机流；顺延写日志并按「投影|状态」计数。
#   · 锁轮列（0-I I-3）：预告拍用专用 RNG 抽定列号，生效拍经 lock_col_override 下发给投影实例；
#     真实迷宫低语者房不设 override，行为不变。
#
# W11b F3（2026-12-08）：
#   · F3-1 投影效果兑现：应用前调 prime_for_projection(ctrl) 预热实例内部节拍，保证每次应用
#     都真正产生预告的机制；brief 与单拍实际效果对齐（石壳反弹/立即挂毒/护符封锁/凶猛攻击）。
#     生效拍内的玩家伤害经 on_projection_damaged 转发（石屑反弹），回合收口经 on_projection_end 清理。
#   · F3-2 P2 镜像切投影专用 RNG（零全局 RNG）。
#   · F3-3 不兼容投影移出本轮袋直到重装，避免「袋里只剩它」时连续顺延。
#
# W11b F4（2026-12-08，§9.5.7）：
#   · 血锁：所有扣血路径（直击/穿透/DoT/核爆/自损）先经 sync_phase_before_clamp 同步 P2/P3，再钳 1。
#   · P3 退出投影/镜像；清理会封死和解的 pending（注废/锁轮/乱权/自动停/混乱列/冻结列/同调）。
#   · 失败无效域：combat_system.evaluate() 经 p3_finale_active(ctrl) 跳过未达成和解的 SPIN 新收益。
#
# 阶段 6（2026-12-20，方案 §9）：
#   · HP 515→535（唯一基础数值改动）；P1/P2/P3 阈值与投影规则不变。
#   · P3 放下武器：和平 none 意图（peace=true，零 RNG），不攻击/不施加强控制/不追加攻击。
#   · P3 三条和解路径（统一 _check_p3_reconciliation，幂等）：
#       1) 有效三连（TripleRule）；2) 结算后最终 grid 出现任意治疗符号（kind=="heal"）；
#       3) 实际消耗 heal_potion 或 purify_potion（consumable_system 使用成功回调，传 item_id）。
#   · 1 HP 钳制保留，仍是最终 BOSS 唯一血锁；其他常规 BOSS 仍可击杀。

# 阶段 6：P1/P2 出击伤害系数（见 on_turn_begin 说明）；P3 放下武器不缩放。
const P1_P2_DAMAGE_MULT := 0.21
const PROJECTION_P1 := [
	preload("res://scripts/battle/gimmicks/rust_armor_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/glass_cannon_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/acid_bomb_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/cocoon_cycle_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/whisper_lock_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/bipolar_phase_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/compulsion_rule_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/emotional_vacuum_gimmick.gd"),
]
const PROJECTION_P2 := [
	preload("res://scripts/battle/gimmicks/abyss_erosion_gimmick.gd"),
	preload("res://scripts/battle/gimmicks/split_ego_gimmick.gd"),
]
const PROJECTION_NAMES := [
	"熔铸护甲", "石屑反弹", "酸蚀挂毒", "茧居节律", "呓语锁轮", "躁抑交替", "律法强迫", "情感剥离",
	"深渊侵蚀", "人格裂变",
]
# W11b F1：兼容判定标签 = 该投影在「投影实例」路径下实际会写/强调的战斗状态（不按房间循环推断）。
# lock/rule/jam 都会在同一拍再叠一层限制，因此纳入 0-C / 0-I 的禁抽集合。
const PROJECTION_TAGS := [
	["armor", "frost"],
	["attack", "reflect"],
	["poison"],
	["armor", "heal"],
	["lock"],
	["attack", "self_damage"],
	["rule"],
	["deprive"],
	["jam"],
	["attack", "armor"],
]
const PROJECTION_ICONS := ["🛡❄", "🪨", "☣", "🐚", "🌀", "🌊", "⚖", "⚫", "🕳", "💔"]
const PROJECTION_BRIEFS := [
	"叠甲并冻结 1 列",
	"本拍受击反弹石屑",
	"立即挂毒",
	"闭合补甲（残血回血）",
	"锁定 1 列",
	"高攻但每拍自损",
	"宣告本拍律法",
	"本拍封锁护符（攻击 ×0.7）",
	"向转轮注入废铁",
	"本拍凶猛攻击（×1.15）",
]
# 已有同调/混乱时的禁抽集合（0-I I-1）：一切会写 pending_* / auto_stop / 组合约束的标签。
const INTERFERENCE_TAGS := ["lock", "rule", "jam", "confuse", "steal", "scramble", "auto_stop", "flashback"]

var _projection_every := 2
var _mirror_base_per := 0.05
var _phase2_hp_ratio := 0.66
var _phase3_hp_ratio := 0.2
var _phase2 := false
var _phase3 := false
var _turns := 0
var _projected := false
var _instances: Array = []
var _p2_room_data: RoomData
# W14-E1：投影可选声明的攻击元素（按 PROJECTION_P1+P2 下标对齐；空/缺省 = none）。
# 只认这里的显式声明，绝不从被投影 Boss 的 RoomData.element / ctrl.enemy_element 自动推导。
var _projection_attack_elements: Array = []

# —— W11b F1：随机袋 / 预告 / 兼容 ——
var _rng := RandomNumberGenerator.new()
var _bag: Array[int] = []
var _excluded: Array[int] = []   # F3-3：本轮不兼容项移出袋，重装时再纳入
var _pending_idx := -1        # 已抽取、待第 T 拍生效
var _pending_turn := -1
var _pending_defer := false   # 抽中不兼容：本拍顺延为普通攻击
var _pending_col := -1        # 锁轮类投影在预告拍定下的列号
var _last_applied := -1       # 上一次生效投影（防连续重复）
var _active_idx := -1
var _active_turn := -1
var _force_attack_this_turn := false
var _preview_text := ""
var _defer_count := 0
var _defer_stats := {}
var _draw_count := 0
var _applied_count := 0
var _refill_count := 0
# —— W11b F5：P3 本拍 SPIN 是否无效（纯呈现状态，判定仍来自 TripleRule 与三条和解路径）——
var _spin_invalid := false
# 阶段 6：P3 恢复/净化消耗品实际消耗后置位，直到进入下一场战斗重置。
var _p3_consumable_reconcile := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	# W11b：抽取发生在 T-1，因此周期至少为 2，保证玩家在 SPIN 前看到预告。
	_projection_every = maxi(2, int(p.get("projection_every", 2)))
	_mirror_base_per = float(p.get("mirror_base_per", 0.05))
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.66))
	_phase3_hp_ratio = float(p.get("phase3_hp_ratio", 0.2))
	# W14-E1：投影攻击元素显式声明表（E4 仍为空；机制先接好，合成测试覆盖）。
	var pae = p.get("projection_attack_elements", [])
	_projection_attack_elements = (pae as Array).duplicate() if pae is Array else []
	_phase2 = false
	_phase3 = false
	_turns = 0
	_projected = false
	# 实例化全部投影 gimmick（不调 on_room_start——房级副作用不触发，on_turn_begin 用参数缺省默认值）
	_instances = []
	for s in PROJECTION_P1 + PROJECTION_P2:
		_instances.append(s.new())
	_p2_room_data = RoomData.new()
	_p2_room_data.kind = "boss"
	_p2_room_data.intents.assign(P2_INTENTS)
	# W11b F1：专用随机流，不碰全局 RNG（同种子同序列，菜单/商店/重复点击不改变）。
	_rng = RandomNumberGenerator.new()
	_rng.seed = int(ctrl.shop_run_seed) ^ 0x5EED
	_pending_idx = -1
	_pending_turn = -1
	_pending_defer = false
	_pending_col = -1
	_excluded.clear()
	_last_applied = -1
	_active_idx = -1
	_active_turn = -1
	_force_attack_this_turn = false
	_preview_text = ""
	_defer_count = 0
	_defer_stats.clear()
	_draw_count = 0
	_applied_count = 0
	_refill_count = 0
	_spin_invalid = false
	_p3_consumable_reconcile = false
	_rebuild_bag(false)
	ctrl.hud._log("🌘 勇者的阴影：万象投影——每 %d 回合复刻 1 个 BOSS 机制（提前一拍预告；HP<%d%% 深渊镜像，HP<%d%% 终极和解：放下武器，三连/治疗符号/恢复·净化消耗品即和解）" % [_projection_every, int(_phase2_hp_ratio * 100), int(_phase3_hp_ratio * 100)])

func on_turn_begin(ctrl) -> void:
	_turns += 1
	_force_attack_this_turn = false
	if _phase3:
		# 阶段 6（方案 §9）：P3 放下武器——退出投影/预告/镜像，只发和平 none 意图（不攻击/不施加强控制）。
		# F5：新一拍开始清除上一拍的「本次 SPIN 无效」呈现状态。
		_spin_invalid = false
		_pending_idx = -1
		_pending_turn = -1
		_pending_defer = false
		_active_idx = -1
		_preview_text = ""
		ctrl.boss_atk_mult = 1.0
		ctrl.enemy_extra_attacks.clear()
		ctrl.enemy_attack_poison = 0
		ctrl.enemy_attack_pierce_pct = 0.0
		ctrl.enemy_self_damage_after = 0
		_apply_p3_intent(ctrl)
		_refresh_hud(ctrl)
		return
	ctrl.boss_atk_mult = 1.0
	_projected = false
	# 0-A：第 T-1 拍抽并公开预告，第 T 拍生效。
	if _turns % _projection_every == _projection_every - 1:
		_draw_next(ctrl)
	if _turns % _projection_every == 0:
		_apply_pending(ctrl)
	if _phase2:
		# 镜像：随机抽玩家停轮符号回敬（伤害 ×（1 + base×mirror_base_per））
		_apply_mirror(ctrl)
		# 意图：非复刻/非顺延拍掷 P2 表（复刻回合由复刻机制决定，如律法覆盖）
		if not _projected and not _force_attack_this_turn:
			ctrl.enemy_intent = ctrl.status_system.roll_intent(_p2_room_data)
	# W14-E1：投影攻击元素只由本次生效投影的显式声明决定；无声明即 none。
	# 只读本表，绝不读 RoomData.element / enemy_element（E0 §5.1 裁定 4）。
	_stamp_projection_attack_element(ctrl, _active_idx)
	# 阶段 6（2026-12-20）：P1/P2 最终 BOSS 出击伤害系数（真实 110 HP S3 硬线：至少 1 个
	# 非作弊通关、不得 100% 死亡）。只压本 BOSS 的伤害倍率；RoomData 的 ATK 30 / 护甲 /
	# 阈值 / 投影 / 镜像 / 玩家侧 / 奖励全部不变；P3 提前 return 且拍首归 1，不吃本系数。
	ctrl.boss_atk_mult *= P1_P2_DAMAGE_MULT


# F3-2：镜像抽样走投影专用 RNG（零全局 RNG）；单独成函数便于 W11F 直接验证。
func _apply_mirror(ctrl) -> void:
	var g: Array = ctrl.grid
	if g.size() > 0 and g[0].size() > 0:
		var sym = g[_rng.randi_range(0, g.size() - 1)][0]
		if sym != null:
			var b: float = sym.base if sym.get("base") != null else 0.0
			if b > 0.0:
				ctrl.boss_atk_mult *= 1.0 + b * _mirror_base_per
				ctrl.hud._log("🌗 深渊镜像：「%s」被回敬——本回合伤害额外 +%d%%" % [sym.name, int(b * _mirror_base_per * 100)])

func on_turn_resolved(ctrl) -> void:
	# F3-1：投影只持续生效拍——回合收口时清理（如情感剥离的护符封锁）。
	_end_active_projection(ctrl)
	if not _phase3:
		return
	var g: Array = ctrl.grid
	# 阶段 6（方案 §9）：三条和解路径统一走 _check_p3_reconciliation（幂等）。
	# 治疗符号只读本次 SPIN 结算后的最终 grid[r][0]（不读旧 SPIN/冻结/剔除格）。
	var valid: bool = TripleRule.is_valid_triple(g, ctrl.grid_elem)
	var heal: bool = _grid_has_heal_symbol(g)
	var reconciled: bool = valid or heal or _p3_consumable_reconcile
	_spin_invalid = not reconciled
	var result_txt := "未满足和解条件"
	if valid:
		result_txt = "有效三连！"
	elif heal:
		result_txt = "治疗符号！"
	elif _p3_consumable_reconcile:
		result_txt = "恢复·净化消耗品！"
	_preview_text = "终极和解：本拍%s — 有效三连 / 治疗符号 / 恢复·净化消耗品即和解" % result_txt
	_refresh_hud(ctrl)
	_check_p3_reconciliation(ctrl)

func on_special_triple(ctrl) -> void:
	# 阶段 6：special 三连入口与 on_turn_resolved 共用同一和解判定，避免两入口各写一套；
	# 只有最终 grid 口径满足任一和解条件才结算（combat acc["triple"] 口径可能不同）。
	if _phase3:
		_check_p3_reconciliation(ctrl)

func on_consumable_used(ctrl, effect: String, item_id: String = "") -> void:
	# 阶段 6：仅 P3 且实际消耗的是 heal_potion / purify_potion 才触发和解（打开商店/查看不经过这里）。
	# consumable_system 在扣次并生效后调用并传入真实 item_id；其余消耗品（含 greater_heal_potion /
	# cleanse_potion / 攻击类）不触发。
	if not _phase3 or ctrl == null:
		return
	if not (item_id in ["heal_potion", "purify_potion"]):
		return
	_p3_consumable_reconcile = true
	_spin_invalid = false
	_preview_text = "终极和解：%s 达成 — 勇者与阴影握手言和！" % item_id
	_refresh_hud(ctrl)
	_check_p3_reconciliation(ctrl)

# 阶段 6：最终 grid 是否出现任意治疗符号（kind=="heal"；不要求三连）。
# 只读当前列首格（SPIN 结算后的最终停轮结果），不读邻格/旧 SPIN/冻结或剔除格。
func _grid_has_heal_symbol(grid: Array) -> bool:
	for r in grid.size():
		var reel = grid[r]
		if not (reel is Array) or (reel as Array).is_empty():
			continue
		var sym = reel[0]
		if sym != null and String(sym.kind) == "heal":
			return true
	return false

# 阶段 6：三条和解路径的统一只读判定（有效三连 / 治疗符号 / P3 恢复·净化消耗品）。
func _p3_reconciliation_ready(ctrl) -> bool:
	if not _phase3 or ctrl == null:
		return false
	if _p3_consumable_reconcile:
		return true
	var g: Array = ctrl.grid
	if _grid_has_heal_symbol(g):
		return true
	return TripleRule.is_valid_triple(g, ctrl.grid_elem)

# 阶段 6：和解结算唯一入口（on_turn_resolved / on_special_triple / on_consumable_used 共用）。
# 幂等：已 peaceful_win 或已离开战斗时绝不二次结算；resolve_peaceful_win 自身亦幂等。
func _check_p3_reconciliation(ctrl) -> bool:
	if not _phase3 or ctrl == null:
		return false
	if ctrl.get("peaceful_win") == true:
		return true
	if not _p3_reconciliation_ready(ctrl):
		return false
	if ctrl.has_method("resolve_peaceful_win"):
		ctrl.resolve_peaceful_win()
	return true

# P0-FINAL：阶段推进与血锁的唯一入口，on_damaged 与 hp_floor 共用，不复制第二套状态机。
# 依据「当前 enemy_hp 比例」而非「单次扣血事件」推进，覆盖直击/穿透/DoT/元素爆发所有扣血路径，
# 包括从 20% 以上一击压到 0 的跨阈值场景（旧 on_damaged 用 return 早退会漏掉 P3）。
# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, dmg: int) -> void:
	_sync_phase_by_hp(ctrl)
	# F3-1：投影生效拍内的受击只转发「投影专用」伤害钩子（石屑反弹等），
	# 不调用复刻实例的 on_damaged，避免把各 BOSS 的房级阶段切换复制到最终 BOSS。
	if _phase3:
		return
	if _active_idx >= 0 and _active_idx < _instances.size():
		var inst = _instances[_active_idx]
		if inst.has_method("on_projection_damaged"):
			inst.on_projection_damaged(ctrl, dmg)


func _sync_phase_by_hp(ctrl) -> void:
	if ctrl == null:
		return
	var hp2: int = int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio)
	var hp3: int = int(float(ctrl.enemy_hp_max) * _phase3_hp_ratio)
	# P2：一次推进，标志位保证不重复触发。
	if not _phase2 and _phase2_hp_ratio > 0.0 and ctrl.enemy_hp <= hp2:
		_phase2 = true
		# W11b F1：每个阶段独立建立随机袋（P2 = P1 八项 + ACT3 两项）。
		_rebuild_bag(false)
		ctrl.hud._log("🌗 深渊镜像：投影升级——追加 Act3 机制，你的符号将被回敬")
		ctrl.hud._popup("🌗 深渊镜像！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	# P3：HP 触及 P3 阈值即进入并锁 1。不再因 P2 刚触发而 return 早退——
	# P0-FINAL 要求致死前置拦截，跨阈值一击也必须立即进入 P3，禁止先归 0 再锁血。
	if _phase2 and not _phase3 and _phase3_hp_ratio > 0.0 and ctrl.enemy_hp <= hp3:
		_phase3 = true
		# F4（§9.5.7 / 0-G）：P3 退出投影/镜像，并清理会封死三连的 pending 效果。
		_spin_invalid = false
		_end_active_projection(ctrl)
		_pending_idx = -1
		_pending_turn = -1
		_pending_defer = false
		_preview_text = ""
		ctrl.pending_jam_reel = -1
		ctrl.pending_lock_reel = -1
		ctrl.pending_steal_reel = -1
		ctrl.pending_chaos = false
		ctrl.pending_auto_stop = false
		ctrl.pending_confuse_reel = -1
		ctrl.pending_attune = false
		ctrl.confused_cols.clear()
		ctrl.pending_interf_types.clear()
		ctrl.frozen_cols.clear()
		ctrl.player_frost = 0
		# 阶段 6：进入 P3 时一并清理追加攻击/毒针/穿透/自损残留，保证玩家不会被攻击或被强控。
		ctrl.enemy_extra_attacks.clear()
		ctrl.enemy_attack_poison = 0
		ctrl.enemy_attack_pierce_pct = 0.0
		ctrl.enemy_self_damage_after = 0
		ctrl.boss_atk_mult = 1.0
		_p3_consumable_reconcile = false
		ctrl.enemy_hp = maxi(1, ctrl.enemy_hp)   # 非暴力：HP 锁 1，无法击杀
		_apply_p3_intent(ctrl)
		ctrl.hud._log("🌕 终极和解：勇者放下武器——HP 锁 1；有效三连 / 治疗符号 / 恢复·净化消耗品即和解")
		ctrl.hud._popup("🌕 终极和解……", Palette.POP_HEAL, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
	# 三形态立绘（纯展示层）：P2 深渊镜像 / P3 终极和解；同一次扣血跨两阈值时只切最终形态。
	if _phase3:
		_show_art(ctrl, ART_PEACE)
	elif _phase2:
		_show_art(ctrl, ART_MIRROR)
	if _phase3:
		ctrl.enemy_hp = maxi(1, ctrl.enemy_hp)   # 非暴力：锁 1 兜底（防 DoT/爆炸等旁路击杀）


# P0-FINAL：致死前置拦截。任何扣血路径（直击/穿透/DoT/元素爆发）收口时由 controller 调用。
# 先按当前 HP 推进阶段（可能刚进入 P3），再声明血锁下限，禁止先归 0 再锁、禁止直接击杀跳过和解。
func hp_floor(ctrl) -> int:
	_sync_phase_by_hp(ctrl)
	return 1 if _phase3 else -1


# F0 I-2：直击/穿透/DoT/核爆/自损的统一前置钩子——在「本次伤害后的 HP（可为 0）」上推进 P2/P3。
# duel_controller 在写入 enemy_hp 之后、记账之前调用；_sync_phase_by_hp 末尾的兜底钳位即血锁。
func sync_phase_before_clamp(ctrl) -> void:
	_sync_phase_by_hp(ctrl)


# 阶段 6 / F0 0-D：P3 终局期间声明失败无效域；其余阶段返回 false，结算路径完全不变。
# 传入 ctrl 时，若本拍最终 grid 已满足和解条件（有效三连/治疗符号/P3 消耗品），
# 不进入失败无效域（正常结算后由 on_turn_resolved 统一和解）。无参调用保持旧接缝兼容。
func p3_finale_active(ctrl = null) -> bool:
	if not _phase3:
		return false
	if ctrl != null and _p3_reconciliation_ready(ctrl):
		return false
	return true


# —— W11b F5（§9.5）：战斗内常驻状态快照 ——
# HUD 唯一读取口：所有值都从本 gimmick 的真实字段与 TripleRule 判定派生，
# 不写状态、不消耗 RNG；HUD 只负责拼接显示，不自行推算阶段/进度。
func status_snapshot(ctrl) -> Dictionary:
	var phase_txt := "P3" if _phase3 else ("P2" if _phase2 else "P1")
	var pool_n: int = PROJECTION_P1.size() if not _phase2 else PROJECTION_P1.size() + PROJECTION_P2.size()
	var pool_label := "P3·已停" if _phase3 else "%s·%d项" % [phase_txt, pool_n]
	var next_name: String = PROJECTION_NAMES[_pending_idx] if _pending_idx >= 0 else ""
	var mirror_on: bool = _phase2 and not _phase3
	return {
		"phase": phase_txt,
		"pool_label": pool_label,
		"pool_size": pool_n,
		"next_name": next_name,
		"deferred": _pending_defer,
		"preview": _preview_text,
		"mirror_on": mirror_on,
		"mirror_layers": 1 if mirror_on else 0,
		"p3_lock": _phase3,
		"p3_ok": _phase3 and _p3_reconciliation_ready(ctrl),
		"p3_cols": _p3_triple_cols(ctrl) if _phase3 else 0,
		"p3_heal": _phase3 and _grid_has_heal_symbol(ctrl.grid),
		"p3_consumable": _phase3 and _p3_consumable_reconcile,
		"spin_invalid": _phase3 and _spin_invalid,
	}


# F5：P3 三连进度（0–3）——仅用于呈现；口径与 TripleRule.is_valid_triple 完全同源：
# 只看前三列、只认同 resource_path 且非废铁/金币、路径为空即 0。
# 因此「3/3」与 p3_ok 必然同时成立，HUD 不会显示与通关判定矛盾的数字。
func _p3_triple_cols(ctrl) -> int:
	if ctrl.grid.size() < 3:
		return 0
	var paths: Array[String] = []
	for r in 3:
		var reel = ctrl.grid[r]
		if not (reel is Array) or (reel as Array).is_empty() or reel[0] == null:
			return 0
		var sym = reel[0]
		if String(sym.kind) in ["trash", "gold"]:
			return 0
		var p := String(sym.resource_path)
		if p == "":
			return 0
		paths.append(p)
	var best := 1
	for p in paths:
		best = maxi(best, paths.count(p))
	return mini(3, best)


# 阶段 6（方案 §9）：P3 放下武器——确定性和平 none 意图（零 RNG），
# 不攻击、不施加强控制（jam/freeze/steal/confusion/规则）、不追加攻击与毒针/穿透/自损。
# 意图在 SPIN 前写入，HUD 照常预告（显示「🕊 放下武器」）。
func _apply_p3_intent(ctrl) -> void:
	ctrl.enemy_intent = {"data": null, "type": "none", "value": 0, "peace": true, "attack_element": "none"}
	_preview_text = "终极和解：勇者放下武器 — 有效三连 / 治疗符号 / 恢复·净化消耗品即和解"


# W14-E1：投影拍的攻击元素声明。idx < 0（非投影拍）不写，交回 IntentDirector.finalize
# 按房间数据收口；声明缺失/非法/非直接意图一律 none。
func _stamp_projection_attack_element(ctrl, idx: int) -> void:
	if ctrl == null or not (ctrl.enemy_intent is Dictionary):
		return
	var it: Dictionary = ctrl.enemy_intent
	var t := String(it.get("type", ""))
	if idx < 0:
		return
	if not (t in ["attack", "heavy", "double"]):
		it["attack_element"] = "none"
		return
	var declared := "none"
	if idx < _projection_attack_elements.size():
		var raw = _projection_attack_elements[idx]
		if raw is String and ElementCounter.is_valid_element(raw) and String(raw) != "none":
			declared = String(raw)
	it["attack_element"] = declared


# ---------------------------------------------------------------------------
# W11b F1：随机袋 / 预告 / 兼容
# ---------------------------------------------------------------------------
func _rebuild_bag(count_as_refill: bool) -> void:
	# F3-3：重装 = 新一轮袋，上一轮移出的不兼容项重新纳入。
	_excluded.clear()
	var n: int = PROJECTION_P1.size() if not _phase2 else PROJECTION_P1.size() + PROJECTION_P2.size()
	_bag.clear()
	for i in n:
		_bag.append(i)
	# Fisher-Yates 只消耗专用 RNG。
	for i in range(_bag.size() - 1, 0, -1):
		var j: int = _rng.randi_range(0, i)
		var t: int = _bag[i]
		_bag[i] = _bag[j]
		_bag[j] = t
	# 重装后首个 ≠ 上一次生效投影（同一投影之间至少隔一个其他投影）。
	if _bag.size() > 1 and _bag[0] == _last_applied:
		var j2: int = _rng.randi_range(1, _bag.size() - 1)
		var t2: int = _bag[0]
		_bag[0] = _bag[j2]
		_bag[j2] = t2
	if count_as_refill:
		_refill_count += 1


func _draw_next(ctrl) -> void:
	if _pending_idx >= 0 or _pending_defer:
		return
	if _bag.is_empty():
		_rebuild_bag(true)
	var idx: int = int(_bag.pop_front())
	# 袋内不重复；兜底：若仍撞上一次生效，与袋内下一项换位（不额外重抽随机流）。
	if idx == _last_applied and not _bag.is_empty():
		var alt: int = int(_bag.pop_front())
		_bag.push_front(idx)
		idx = alt
	_draw_count += 1
	_pending_turn = _turns + 1
	var reason := _incompat_reason(idx, ctrl)
	if reason != "":
		# 0-A：不兼容 → 本拍普通攻击；F3-3：该投影移出本轮袋直到重装，
		# 避免「袋里只剩它」时连续顺延；不反复重抽、不额外消耗随机流。
		_pending_idx = -1
		_pending_defer = true
		if not _excluded.has(idx):
			_excluded.append(idx)
		_defer_count += 1
		var key := "%s|%s" % [PROJECTION_NAMES[idx], reason]
		_defer_stats[key] = int(_defer_stats.get(key, 0)) + 1
		_preview_text = "投影预告：⏭ %s %s — 顺延（%s），本拍普通攻击" % [
			PROJECTION_ICONS[idx], PROJECTION_NAMES[idx], reason]
		ctrl.hud._log("🌘 投影顺延（%s，第 %d 拍）：【%s】与 %s 冲突 → 移出本轮袋；本拍普通攻击" % [
			_room_label(ctrl), _pending_turn, PROJECTION_NAMES[idx], reason])
		_refresh_hud(ctrl)
		return
	_pending_idx = idx
	_pending_defer = false
	_pending_col = _roll_lock_col(idx, ctrl)
	var brief := _brief_for(idx)
	_preview_text = "投影预告：%s %s — %s" % [PROJECTION_ICONS[idx], PROJECTION_NAMES[idx], brief]
	ctrl.hud._log("🌘 投影预告（第 %d 拍）：%s %s — %s" % [
		_pending_turn, PROJECTION_ICONS[idx], PROJECTION_NAMES[idx], brief])
	_refresh_hud(ctrl)


func _apply_pending(ctrl) -> void:
	if _pending_defer:
		# 已公开普通攻击：强制 attack，避免 P2 意图表把顺延拍改成重击/混乱。
		_pending_defer = false
		_pending_turn = -1
		_force_attack_this_turn = true
		var att: IntentData = ctrl.status_system.intent_def("attack")
		ctrl.enemy_intent = {"data": att, "type": "attack", "value": int(ctrl.enemy_atk)}
		_preview_text = "投影顺延：本拍普通攻击（%d）" % int(ctrl.enemy_atk)
		ctrl.hud._log("🌘 投影顺延：第 %d 拍普通攻击（%d）" % [_turns, int(ctrl.enemy_atk)])
		_refresh_hud(ctrl)
		return
	if _pending_idx < 0:
		return
	var idx: int = _pending_idx
	_pending_idx = -1
	_pending_turn = -1
	_projected = true
	_active_idx = idx
	_active_turn = _turns
	_last_applied = idx
	_applied_count += 1
	# F3-1：投影实例复用会累计内部节拍——应用前按次预热，保证本拍必出预告的机制。
	if _instances[idx].has_method("prime_for_projection"):
		_instances[idx].prime_for_projection(ctrl)
	# I-3：锁轮列由预告拍定下，生效拍下发；仅投影实例设置 override。
	if PROJECTION_TAGS[idx].has("lock") and _pending_col >= 0:
		_instances[idx].lock_col_override = _pending_col
	ctrl.hud._log("🌘 投影：复刻【%s】机制！" % PROJECTION_NAMES[idx])
	_instances[idx].on_turn_begin(ctrl)
	if PROJECTION_TAGS[idx].has("lock"):
		_instances[idx].lock_col_override = -1
	_preview_text = "投影生效：%s %s — %s" % [PROJECTION_ICONS[idx], PROJECTION_NAMES[idx], _brief_for(idx)]
	_refresh_hud(ctrl)


# F3-1：投影生效拍结束——转发给实例清理只应持续本拍的状态，然后复位活动下标。
func _end_active_projection(ctrl) -> void:
	if _active_idx < 0:
		return
	if _active_idx < _instances.size():
		var inst = _instances[_active_idx]
		if inst.has_method("on_projection_end"):
			inst.on_projection_end(ctrl)
	_active_idx = -1


# F2：预告/生效文案写入后立即刷新 HUD（enemy_mechanic_label 经 rhythm_window 读取）。
# 不依赖回合流调用点恰好排在 on_turn_begin 之后：房间开场与直接钩子调用都能在 SPIN 前看到。
func _refresh_hud(ctrl) -> void:
	if ctrl == null:
		return
	# W11b F4：用 get() 探测 hud，允许只读接缝（测试探针）不带 HUD 时直接跳过刷新。
	var h = ctrl.get("hud")
	if h != null:
		h._refresh_meta()


func _incompat_reason(idx: int, ctrl) -> String:
	var tags: Array = PROJECTION_TAGS[idx]
	var states: Array[String] = []
	if bool(ctrl.pending_attune):
		states.append("已有同调")
	if int(ctrl.pending_confuse_reel) >= 0:
		states.append("已有混乱")
	if int(ctrl.pending_steal_reel) >= 0:
		states.append("已有夺轮")
	if int(ctrl.pending_lock_reel) >= 0:
		states.append("已有锁轮")
	if int(ctrl.pending_jam_reel) >= 0:
		states.append("已有注废")
	if bool(ctrl.pending_chaos):
		states.append("已有乱权")
	if ctrl.debuffs != null and ctrl.debuffs.has("blind"):
		states.append("已有目盲")
	if states.is_empty():
		return ""
	var forbidden: Array = []
	if bool(ctrl.pending_attune) or int(ctrl.pending_confuse_reel) >= 0:
		# 0-I I-1：已有同调/混乱 → 禁抽一切会写 pending_*/auto_stop/组合约束的投影。
		forbidden = INTERFERENCE_TAGS
	elif int(ctrl.pending_steal_reel) >= 0:
		# 0-C 已有夺轮：禁抽同调类 / 混乱类。
		forbidden = ["rule", "confuse"]
	elif int(ctrl.pending_lock_reel) >= 0:
		# 0-C 已有锁轮：禁抽与锁轮列冲突的固定列规则。
		forbidden = ["lock"]
	elif ctrl.debuffs != null and ctrl.debuffs.has("blind"):
		# 0-C 已有目盲：禁抽强制重转类。
		forbidden = ["scramble", "flashback"]
	else:
		return ""
	for t in forbidden:
		if tags.has(t):
			return "/".join(states)
	return ""


func _roll_lock_col(idx: int, ctrl) -> int:
	if not PROJECTION_TAGS[idx].has("lock"):
		return -1
	return _rng.randi_range(0, maxi(0, int(ctrl.REELS) - 1))


func _brief_for(idx: int) -> String:
	if PROJECTION_TAGS[idx].has("lock") and _pending_col >= 0:
		return "锁定第 %d 列" % (_pending_col + 1)
	return String(PROJECTION_BRIEFS[idx])


func _room_label(ctrl) -> String:
	if ctrl == null or ctrl.room_index < 0 or ctrl.room_index >= ctrl.ROOMS.size():
		return "?"
	return String(ctrl.ROOMS[ctrl.room_index].name)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


# 0-B：预告槽位（battle_hud 的 enemy_mechanic_label 经 rhythm_window 读取）。
func rhythm_window(_ctrl) -> String:
	return _preview_text


# —— W11b F1 测试只读接缝 ——
func preview_text() -> String:
	return _preview_text


func pending_name() -> String:
	return PROJECTION_NAMES[_pending_idx] if _pending_idx >= 0 else ""


func pending_deferred() -> bool:
	return _pending_defer


func last_projection_name() -> String:
	return PROJECTION_NAMES[_last_applied] if _last_applied >= 0 else ""


func bag_size() -> int:
	return _bag.size()


func excluded_count() -> int:
	return _excluded.size()


func draw_count() -> int:
	return _draw_count


func applied_count() -> int:
	return _applied_count


func refill_count() -> int:
	return _refill_count


func defer_count() -> int:
	return _defer_count


func defer_stats() -> Dictionary:
	return _defer_stats.duplicate()


func pending_lock_col() -> int:
	return _pending_col
