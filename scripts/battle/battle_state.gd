class_name BattleState
extends RefCounted
# 只读状态快照（P1 抽取自 duel_controller.gd）
# 设计：controller.state 每次访问返回一份最新快照；battle_hud 只从中读数据，
# 不再直读 controller 的私有字段（grid/meta/enemy_*/charm_*/player_* 等）。
# 逻辑/动作仍走 controller 的语义方法（_cat_max/_on_*_pressed/_roll_* 等，属 P2 信号范畴）。
# 详见 docs/[已完成]代码审查与优化建议.md「问题 2 / 阶段 P1」。

var grid: Array = []
var grid_elem: Array = []
var grid_src: Array = []
var reward_choices: Array = []          # 元素混合（RewardData / dict），保持未泛型
var room_index: int = 0
var REELS: int = 3
var meta: Dictionary = {}
var gold: int = 0
var enemy_intent: Dictionary = {}
var enemy_element: String = "none"
var selected_loadout: Array[String] = []
var run_symbol_bonus: Dictionary = {}
var ROWS: int = 1
var ROOMS: Array[RoomData] = []
var LOADOUT_MIN: int = 1
var WEAPON_POOL: Array[String] = []
var UNCAPPED: int = -1
var selected_skills: Array[String] = []
var selected_charms: Array[String] = []
var run_shield_next: int = 0
var run_power_bonus: int = 0
var pool: Array[Array] = []
var loadout_names: Array[String] = []
var in_loadout: bool = false
var game_state: int = DuelController.FlowState.PLAYING   # 与 controller.game_state 同步（FlowState 枚举）
var enemy_status: Dictionary = {}
var charge_points: int = 0               # T21 元素充能进度（HUD 充能条读取）
var charge_elem_counts: Dictionary = {}  # 2026-08-14 主导元素：本回合各元素克制命中数（HUD 充能条显示主导）
var player_frost: int = 0                # T30 寒霜侵蚀：玩家 frost 层数（HUD 玩家状态行）
var frozen_cols: Array = []              # T30 本回合冻结列（HUD 冻结格标记）
var pending_jam_reel: int = -1           # 本回合干扰列（按停变废铁，HUD 红框标记；-1 无）——2026-08-14 UX
var pending_lock_reel: int = -1          # 本回合锁轮列（按停保留旋转前符号，HUD 黄框标记；-1 无）——2026-08-14 UX
# W3（2026-12-06）：轻量干扰统一状态的对读快照
var pending_steal_reel: int = -1         # 夺轮目标列（-1 无）
var pending_chaos: bool = false          # 乱权（scramble）已置位
var pending_auto_stop: bool = false      # 旧夺轮兼容镜像（W3 起不驱动逐列停）
var lock_cols: Array = []                # 本轮锁轮列（基础有效/组合无效）
# W4（2026-12-06）：重型干扰（同调/混乱）对读快照
var pending_attune: bool = false         # 同调已置位（下一回合仅有效三连）
var pending_confuse_reel: int = -1       # 混乱目标列（HUD 紫框标记；-1 无）
var confused_cols: Array = []            # 本轮混乱列（结算/HUD 读取，最多一列）
var player_status: Dictionary = {}       # 2026-08-09：玩家侧 DoT（{"poison": 层数}，HUD 状态行读取）
var player_dot_bomb_stacks: int = 10     # 2026-08-09：玩家 DoT 爆炸阈值（HUD 警示色判定）
var shop_reroll_used: int = 0            # 2026-08-09 商店刷新：本房间歇期已刷次数（价格 = base + used×step）
var free_spin_budget: int = 2            # T3-J3：本局共享免费重转剩余预算
var heal_consumable_used_this_room: bool = false   # T3-J4：本房是否已用过治疗消耗品
var enemy_armor_max: int = 0
var consumable_slots: Array[Dictionary] = []
var locked_consumable_slot: int = -1     # 天平审判官：律法惩罚锁定的腰带格（-1 = 未锁定）
var CONSUMABLE_CAP: int = 4
# 净化完全走消耗品（净化药剂·charges 用尽即移出腰带），battle_state 不再缓存 purify_* 字段
var charm_room_shield: int = 0
var charm_power_bonus: int = 0
var charm_shield_trickle: int = 0
var charm_heal_trickle: int = 0
var charm_interf_resist: int = 0
var charm_damage_mult: float = 1.0
var charm_dot_reduce: int = 0            # 2026-08-09 蚀毒壁垒护符：挂毒量 -N/回合（gimmick 读取）
var deprived_level: int = 0              # 无名虚空：装备剥夺开关（0=正常 / 1=护符禁 / 2=护符+技能禁，HUD 概览显示）
var room_element_mult: Dictionary = {}    # 元素精华：本房间内元素 → 强制克制倍率（新房间清零，HUD 房间行显示）
var turn_count: int = 1
var SKILL_POOL: Array[String] = []
var skill_max: int = 1
var shop_offers: Array[Dictionary] = []
var selected_consumables: Array[String] = []
var reward_is_boss: bool = false
var player_shield: int = 0
var ward_element: String = "none"   # W14-E1：本 SPIN 元素守护候选（none = 无）
var player_hp_max: int = 100
var player_hp: int = 100
var loadout_max: int = 2
var ITEM_POOL: Array[String] = []
var enemy_name: String = "敌人"
var enemy_hp_max: int = 120
var enemy_hp: int = 120
var enemy_atk: int = 14            # 敌人攻击力（快照完整性；HUD 未来展示用）
var enemy_armor: int = 0
var charm_max: int = 1
# N-03（2026-11-21）：只读伤害分解账本（结算层顺带产出，UI/测试只读不重算）。
var damage_preview = null   # DamagePreview；房间未结算时为 null


# P2 架构还债（2026-08-24）：快照构建从 duel_controller._build_state 迁入——
# 数据类自带工厂，controller 只留 state getter 一行转发。
static func build(ctrl) -> BattleState:
	var s := BattleState.new()
	s.grid = ctrl.grid
	s.grid_elem = ctrl.grid_elem
	s.grid_src = ctrl.grid_src
	s.reward_choices = ctrl.reward_choices
	s.room_index = ctrl.room_index
	s.REELS = ctrl.REELS
	s.meta = ctrl.meta
	s.gold = ctrl.gold
	s.enemy_intent = ctrl.enemy_intent
	s.enemy_element = ctrl.enemy_element
	s.selected_loadout = ctrl.selected_loadout
	s.run_symbol_bonus = ctrl._reward_system.run_symbol_bonus
	s.ROWS = ctrl.ROWS
	s.ROOMS = ctrl.ROOMS
	s.LOADOUT_MIN = ctrl.LOADOUT_MIN
	s.WEAPON_POOL = ctrl.WEAPON_POOL
	s.UNCAPPED = ctrl.UNCAPPED
	s.selected_skills = ctrl.selected_skills
	s.selected_charms = ctrl.selected_charms
	s.run_shield_next = ctrl._reward_system.run_shield_next
	s.run_power_bonus = ctrl._reward_system.run_power_bonus
	s.pool = ctrl.pool
	s.loadout_names = ctrl.loadout_names
	s.in_loadout = ctrl.in_loadout
	s.game_state = ctrl.game_state
	s.enemy_status = ctrl.enemy_status
	s.charge_points = ctrl.charge_points
	s.charge_elem_counts = ctrl._charge_elem_counts
	s.player_frost = ctrl.player_frost
	s.frozen_cols = ctrl.frozen_cols
	s.pending_jam_reel = ctrl.pending_jam_reel
	s.pending_lock_reel = ctrl.pending_lock_reel
	s.pending_steal_reel = ctrl.pending_steal_reel
	s.pending_chaos = ctrl.pending_chaos
	s.pending_auto_stop = ctrl.pending_auto_stop
	s.lock_cols = ctrl.lock_cols
	s.pending_attune = ctrl.pending_attune
	s.pending_confuse_reel = ctrl.pending_confuse_reel
	s.confused_cols = ctrl.confused_cols
	s.player_status = ctrl.player_status
	s.player_dot_bomb_stacks = ctrl.player_dot_bomb_stacks
	s.enemy_armor_max = ctrl.enemy_armor_max
	s.consumable_slots = ctrl.consumable_slots
	s.locked_consumable_slot = ctrl.locked_consumable_slot
	s.CONSUMABLE_CAP = ctrl.CONSUMABLE_CAP
	s.charm_room_shield = ctrl.charm_room_shield
	s.charm_power_bonus = ctrl.charm_power_bonus
	s.charm_interf_resist = ctrl.charm_interf_resist
	s.charm_damage_mult = ctrl.charm_damage_mult
	s.charm_dot_reduce = ctrl.charm_dot_reduce
	s.deprived_level = ctrl.deprived_level
	s.room_element_mult = ctrl.room_element_mult
	s.turn_count = ctrl.turn_count
	s.SKILL_POOL = ctrl.SKILL_POOL
	s.skill_max = ctrl.skill_max
	s.shop_offers = ctrl._shop_system.shop_offers
	s.shop_reroll_used = ctrl._shop_system.reroll_used
	s.free_spin_budget = ctrl.free_spin_budget
	s.heal_consumable_used_this_room = ctrl.heal_consumable_used_this_room
	s.selected_consumables = ctrl.selected_consumables
	s.reward_is_boss = ctrl.reward_is_boss
	s.player_shield = ctrl.player_shield
	s.ward_element = ctrl.ward_element
	s.player_hp_max = ctrl.player_hp_max
	s.player_hp = ctrl.player_hp
	s.loadout_max = ctrl.loadout_max
	s.ITEM_POOL = ctrl.ITEM_POOL
	s.enemy_name = ctrl.enemy_name
	s.enemy_hp_max = ctrl.enemy_hp_max
	s.enemy_hp = ctrl.enemy_hp
	s.enemy_atk = ctrl.enemy_atk
	s.enemy_armor = ctrl.enemy_armor
	s.charm_max = ctrl.charm_max
	s.damage_preview = ctrl.damage_preview
	return s
