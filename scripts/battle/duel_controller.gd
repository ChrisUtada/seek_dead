class_name DuelController
extends Control
# ============================================================================
# 官方对决控制器（DuelController）：由原型 prototypes/reel_combat/reel_combat.gd 迁移而来。
# 符号数据层：scripts/battle/symbol_data.gd（SymbolData 资源）、WeaponData.symbols、
#   8 把武器 .tres、ItemData（合并原 ConsumableData/CharmData）+ 8 个 .tres。
# 铁砧元进度存档于 SaveSystem.lobby_data["anvil_meta"]（与项目统一 JSON 存档）。
# 全代码 UI（Control 树），可直接作为 duel.tscn 脚本运行（F6）或由 RoomManager 进入。
#
# 拆分（docs/[已完成]duel_controller拆分方案B.md）：M0–M6 历史增量注释已清理；职责分区——
#   存档 MetaStore / 商店 ShopSystem / 奖励 RewardSystem / 整备 LoadoutSystem
#   均为 RefCounted 子系统（scripts/systems/），本文件只留编排 + 薄转发 + 战斗核心。
#   各子系统 _init(ctrl: DuelController) 注入本 controller，_ctrl 均已标类型（编译期检查）。
# ============================================================================

const TRASH_SYMBOL = preload("res://resources/symbols/trash.tres")
const GOLD_SYMBOL = preload("res://resources/symbols/gold.tres")
# M-02b：章节头 UI 与章节数据（只读）
const CHAPTER_INTRO_SCENE = preload("res://scenes/ui/chapter_intro.tscn")
const ChapterInfo = preload("res://scripts/systems/chapter_info.gd")
# 体验单（2026-12-10）：局内存档（单槽，只在房间之间；与 lobby_data 分离）。
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
# 元素精华（消耗品）：使用后向当前房间转轮池注入对应元素的攻击符号（多一种攻击方式，新房间失效）
const ESSENCE_SYMBOLS: Dictionary = {
	"fire":   preload("res://resources/symbols/essence_fire.tres"),
	"ice":    preload("res://resources/symbols/essence_ice.tres"),
	"poison": preload("res://resources/symbols/essence_poison.tres"),
	"light":  preload("res://resources/symbols/essence_light.tres"),
	"dark":   preload("res://resources/symbols/essence_dark.tres"),
}
const ESSENCE_POOL_WEIGHT := 7.0           # 精华符号注入权重（≈普通武器 3-5 的 1.5-2 倍：让带子有 2-4 格，2/3 连可达成）
# T22：平衡常量全部收敛于 BalanceConfig（resources/config/balance_config.tres，Inspector 可编辑）
const BALANCE = preload("res://resources/config/balance_config.tres")
# M4-01：ACT1 Demo 开关 + 内容白名单（resources/config/demo_config.tres，enabled 或导出 custom_features 启用）
const DEMO_CONFIG = preload("res://resources/config/demo_config.tres")
var demo_config = DEMO_CONFIG   # 无 class_name：避免 headless 首次加载的全局类缓存依赖
# N-03：只读伤害分解账本类（不注册 class_name，避免 headless 类缓存）
const DAMAGE_PREVIEW = preload("res://scripts/battle/damage_preview.gd")

# Phase 1 组件化：UI 复用场景与脚手架（按钮/面板/卡片构建均在 battle_hud 与各 screen，本控制器不再持有）

# 可选物品池（整备界面从这里自由勾选，真实 .tres 数据）。
# Phase D 软注册表清理：改为文件夹自动扫描，新增内容只需在对应 resources/ 子目录放 .tres，
# 不再手写路径数组（见 _ready 内的 ResourceScan 填充）。默认空，待 _ready 填充。
var WEAPON_POOL: Array[String] = []
var ITEM_POOL: Array[String] = []
# Phase C 主动技能：携带后其符号进入转轮，连线命中施加限时增益
var SKILL_POOL: Array[String] = []

# 携带约束（Phase G）：四类各自占【独立槽位】，互不算总、不共享上限。
# 【初始配额】武器 2 · 增益 1 · 消耗品 1 · 护符 1（合计 5——仅为初始值之和，**不是**共享闸门；
#   任一类满槽绝不影响其他类，杜绝旧 TOTAL_MAX 时代「带满护符就买不了武器」的误判）。
# 【成长方式】统一「买即开槽」：商店购买某类物品时，若该类当前槽位已满且未触天花板，
#   本次购买直接把该类上限 +1（不单独售卖抽象的「槽扩展」商品）。
#   节奏闸门 = 固定目录价（同类同价，见 _shop_price）+ 各类硬上限；不再随持数递增。
# 【天花板：按「进池 / 不进池」分野，不按类别拍脑袋】
#   · 进池类（武器 weapon）→ **硬上限 2**（2026-08-07 拍板：主手+副手，商店不可买第 3 把，
#     cat_cap("weapon")=2；原「UNCAPPED + 稀释自刹车」语义已失效，哨兵常量仅留给逻辑分支复用）。
#     武器符号挤进同一条转轮带；硬限 2 后武器符号密度恒定，稀释只来自技能种类（封顶 3）/
#     MISS / 废铁注入 / 符号灌注（见 docs/[已完成]整备结构_技能槽上限与频率规范.md §4.3）。
#     武器硬限 2 已是主闸门，固定目录价（同类同价）为辅，双闸门足矣。
#   · 技能 skill（2026-08-10 起退出 UNCAPPED）→ 硬上限 3（初始 1 → 商店买到 3）。
#     武器硬限 2 把，若技能无上限则技能符号（功能/buff）无限挤占主输出带子——不对称稀释
#     （见 docs/[已完成]整备结构_技能槽上限与频率规范.md）。
#   · 不进池类（消耗品 active · 护符 passive）→ **硬天花板**（2 / 3）。
#     它们不进转轮、零稀释代价、没有任何自然刹车（尤其护符是「唯一收集乘区」，
#     纯收益、越多越强），故必须硬限量，否则乘区无限叠加直接崩坏数值。
# 初始配额（每局开局值；_full_reset 以此为准；weapon=2 + loadout_min=2 强制双武器，见 balance_config.slot_init）
var SLOT_INIT: Dictionary = BALANCE.slot_init
const UNCAPPED := -1        # 天花板哨兵值：该类无上限，仅由稀释效应约束（当前类别均已设硬上限，哨兵仅供逻辑分支）
const CONSUMABLE_CAP := 4   # 消耗品腰带上限（不进池，硬限；每格独立持有、允许同类重复占格）
const CHARM_CAP      := 3   # 护符槽天花板（不进池、唯一收集乘区，严格硬限）
var LOADOUT_MIN: int = BALANCE.loadout_min   # 武器最小携带数（T22：来自平衡配置）
# 房间序列排序权重：normal/elite 在前、boss 殿后（同档按路径稳定排序）
const ROOM_KIND_RANK := {"normal": 0, "elite": 0, "chest": 1, "event": 1, "camp": 1, "boss": 2}
# 各类当前上限：每局从初始配额起步（武器 2 起步 + loadout_min=2 强制双武），商店「买即开槽」逐步逼近天花板（武器硬限 2 / 技能硬限 3，_full_reset 重置）
var loadout_max: int = int(BALANCE.slot_init["weapon"])
var skill_max: int = int(BALANCE.slot_init["skill"])
var charm_max: int = int(BALANCE.slot_init["passive"])

const REELS = 3
const ROWS = 1

# 房间难度曲线（ante）：数值见 balance_config.tres（ante_act_step_*/ante_room_step_*，T22 资源化）。
# 等价关系：原 1.15^idx（每幕恰 4 房）= (1.15^4)^(act-1)·1.15^(幕内位置)。T25 房数重排（2026-08-09）后每幕 8 房、
# BOSS 幕内位置 ria=3→7（ante 倍率随 ria 自动爬升，数值待 F6 复核）。当前手感：幕1/2/3 BOSS HP ≈ 266/771/2140。
# M1-03：新档改为只播种基础子集（MetaStore.STARTER_*），SMALL_OWNED 调试开关已删除（不再需要压缩全池）。

# M4 房奖励池（每清一房随机 3 选 1；Boss 房走同池但标为「残余物」）。
# Phase D 资源化：改为扫描 resources/rewards/*.tres（RewardData），见 _ready 内填充。
var REWARD_POOL: Array[RewardData] = []

# T6 精英房专属「战前补给」奖励池（扫描 resources/rewards/elite/）。
# 精英房卡在每个 BOSS 前，定位为「补给锚点」而非普通小增益 / BOSS 战力飞跃，
# 故与普通房奖励池解耦，提供 金币囤 / 铁砧点 / 结界备战 三类 prep 选项。
var ELITE_REWARD_POOL: Array[RewardData] = []

# 房间序列（肉鸽逐房推进）。
# 2026-08-09 拆分：意图/状态定义与查询（INTENT_DEFS / STATUS_DEFS / _roll_intent / _status_*）迁至 StatusSystem。
# Phase D 资源化：改为扫描 resources/rooms/*.tres（RoomData），见 _ready 内填充。
var ALL_ROOMS: Array[RoomData] = []          # 全量房间池（扫描收集；_build_run 从中按幕抽 24 房 + 真·最终槽）
var ROOMS: Array[RoomData] = []             # 当前一局的房序列（每局 _full_reset 时由 _build_run 重建：24 房 + 真·最终）

# 当前线性房间入口状态。RoomData 提供房型/幕次，ROOMS + room_index 提供正式进度。
var current_room: RoomData = null
var current_act: int = 1
var current_room_ria: int = -1              # 入场后的实际幕内战斗序号（ante_scale 扫描口径）

# grid[reel][row] = SymbolData 引用
var grid = []
# grid_elem[reel][row] = 该格符号的「有效元素」（武器元素继承后的实际元素，用于逐符号克制结算）
var grid_elem = []
# grid_src[reel][row] = 实际停中格的来源武器 id。符号族仍负责同族连线，来源负责完整图标与物品特性。
var grid_src: Array = []
# 单源或无来源格子的图标兜底；多源格必须读 grid_src / 带子 entry[2]，不能再只显示最高攻来源。
var _sym_src_map: Dictionary = {}
# 每把武器的「伤害符号个数」。用于决定非斩击的伤害符号是否也跟随武器图标：
# 规则（2026-11-16 定）—— *_slash 永远跟随；其余伤害符号只在该武器只有它一个 damage 时才跟随。
# 依据：90 把武器里有 16 把带 2 个伤害符号（dawn_blade 的 holy_slash+dawn_light、
# rune_repeater 的 pistol_shot+arrow_shot 等），若一律跟随，这两格会显示同一张武器图，
# 但两格伤害不同 —— 等于抹掉符号区分度，比不显示武器图标更糟。
var _weapon_damage_count: Dictionary = {}

## 该符号在该来源武器下是否要用「武器图标」代替自己的符号图标。
func _symbol_follows_weapon(s: SymbolData, wid: String) -> bool:
	if s == null:
		return false
	if s.resource_path.ends_with("_slash.tres"):
		return true
	if wid == "" or String(s.kind) != "damage":
		return false
	return int(_weapon_damage_count.get(wid, 99)) == 1

# 合并后的加权符号池：元素为 [SymbolData, weight, element]（element = 有效元素）
var pool: Array[Array] = []
var loadout_names: Array[String] = []
# 基础键 = 符号路径，保留单源/技能/旧探针口径；扩展键 = 符号路径|武器id，保存该来源自己的数值。
var _weapon_power_map: Dictionary = {}
var _item_crit_map: Dictionary = {}
var _item_crit_chance_map: Dictionary = {}
var _item_pierce_map: Dictionary = {}
var _item_pierce_at: Dictionary = {}
var _item_status_bonus: Dictionary = {}
var _source_archetype_map: Dictionary = {} # 武器id -> WeaponData.Archetype，用于同源三连原型效果
# 2026-11-15 转轮凑牌 Step 2：牌谱判定需要的来源类别与元素。
# 技能符号段在 pool_items 里没有来源 id（grid_src 为空），所以技能牌改用「符号归属」判断，
# 不动 build_pool 的既有结构，避免影响同源三连与专精倍率的现有语义。
var _pattern_enemy_atk_mult: float = 1.0   # 牌谱对「本次敌方攻击」的乘区（W02），每回合重置
var _source_element_map: Dictionary = {}   # 武器id -> 武器元素
var _skill_sym_kind: Dictionary = {}       # 技能符号 resource_path -> 该符号元素
var _source_weapon_type_map: Dictionary = {} # 武器id -> WeaponData.WeaponType，用于远程穿透
# T3-1（对应基线 §5 T3-1，2026-11-26）：武器 id -> WeaponData，供攻击后的状态概率触发查询（combat_system._phase_migrated_status）。
# 只在池重建时刷新，结算路径不遍历它之外的资源，因此不改变既有伤害语义。
var _weapon_data_by_id: Dictionary = {}
var pool_items: Array[Dictionary] = []              # 装备自洽：每件装备一段 [ {name, hit, syms:[[SymbolData, weight, element]]} ]，_build_strips 据此生成各自的转轮子带

var _busy: bool = false                 # 旋转序列进行中，防重入
var _eval_adv := false                  # _evaluate 阶段2：本回合是否触发过「克制」
var _eval_dis := false                  # _evaluate 阶段2：本回合是否触发过「抵抗」
var _elem_triple := false               # 同元素3格触发元素共鸣：共鸣增伤与状态强化，不再自动必暴+核爆
var _last_triple := false               # 保留（重转机制移除后暂未使用，供未来重转设计）
var train_points := 0                    # ⚠ 已废弃（训练点系统 2026-08-14 移除），保留字段兼容旧存档读取

var player_frost := 0                    # T30 寒霜侵蚀：玩家 frost 层数（每层冻结转轮 1 列，上限见 frost StatusDef.max_cols）
var frozen_cols: Array[int] = []         # T30：本回合被冻结的列（失效格：不参与匹配/结算），每轮 _begin_spin 重选
var player_status: Dictionary = {}       # 2026-08-09 酸蚀恶鬼：玩家侧 DoT（{"poison": 层数}），本房清零；tick/爆炸由 gimmick 结算（acid_bomb_gimmick.on_turn_begin）
var player_dot_bomb_stacks: int = 10     # 2026-08-09：玩家 DoT 爆炸阈值（HUD 警示用；gimmick on_room_start 按 gimmick_params 覆盖）

# —— 实体转轮带（方案 A）：权重 = 带子上该符号的格子数，落点由停止时机决定 ——
# 2026-08-09 拆分：转轮状态/旋转逻辑迁至 ReelSystem（scripts/battle/reel_system.gd），
# 本控制器仅保留共享状态（grid / pending_* / pool_items）与输入入口（reel_system 调用）。

# 物品强度轴基准（P3）：伤害 = (物品 base_power × 符号 base 偏移) × 连线 × 克制。
# 2026-08-07 重构（T12）：伤害只由武器攻击力决定，BASE_POWER_REF 已退役。

# S12 局内金币升级 4 轨道（T3 重构收敛版：数据驱动，不新增乘区；每局清零，管局内临时）
# 设计：爆炸感来自「在现有 3 乘区(连线/护符·增益/克制)内做深」，而非开第 4 条独立乘区。
#   · power  训练：锋锐 —— +基础伤害（喂入全部乘区，线性保底）
#   · line   连线精通 —— 匹配连线倍率 +N（深化 lane1，仅 ≥2 的同符号生效）
#   · shield 训练：壁垒 —— 每房开局护盾 +N（韧性保底，少量）
#   · hp_max 训练：体魄 —— 生命上限 +N（替换 joker，§7.4 拍板）
# 收敛决策（2026-08-07）：原 6 轨的 精准/回复 已删——精准由武器 hit_rate 自带（命中成长=换武器），
# 注：不设自动停止上限——转轮何时停完全由玩家决定，不操作就一直转。

var current_gimmick = null              # 当前房间 BOSS 机制实例（S10 T2 赋值；非 BOSS 房为 null，钩子空安全跳过）
var boss_atk_mult := 1.0                # S10 T2：敌人→玩家伤害倍率（whisper_lock 呓语锁轮强化），每玩家回合重置为 1.0 后由 gimmick 命中时设 1.5
var boss_trash := 0                     # S10 T2：深渊侵蚀注入的额外废铁格数（每列），_build_strips 落实，默认 0
var boss_trash_purify_used := false      # W1/C5：净化「部分净化」每房只能生效一次

# 整备（M3–M6）：玩家自由勾选武器 / 消耗品 / 护符三分类
var in_loadout := false
var in_interroom := false   # 房间歇态：房奖励结算后、进下一房前（opt-in 商店，替代强制全屏商店）
var selected_loadout: Array[String] = []          # 玩家勾选的武器路径（当前已装备，子集于本局仓库）
# G2-1 本局武器仓库：本局实际拥有（开局携带 + weapon_acquire 获得 + 换下保留）的武器路径。
# 与 meta["owned_weapons"]（局外永久解锁/图鉴资格）严格分离：本字段不落盘，每局重置。
var run_weapon_inventory: Array[String] = []
# 本局固定种子（每局重置一次，不消耗战斗/奖励 RNG）。
# 固定目录价后不再参与定价；现供 RunSetup 特殊房 RNG（special_rng.seed = seed ^ 0x5A17）
# 与 DraftComposer RNG（DraftComposer.derive_run_seed）派生，保证同种子同输入下可复现。
# 名称保留沿用，勿删。
var shop_run_seed: int = 0
# 测试/探针用显式 run_seed 入口（2026-12-04）。
# -1 = 生产默认：每局取墙钟（行为与旧版一致，跨进程随机）。
# >= 0 = 固定种子：本局所有派生随机（特殊房 / Draft）都由它决定，跨进程逐项一致。
# 产品代码不得写死；只有测试驱动 / 探针设置它。
var forced_run_seed: int = -1
var selected_consumables: Array[String] = []      # 玩家勾选的消耗品路径
var selected_charms: Array[String] = []           # 玩家勾选的护符路径
var selected_skills: Array[String] = []           # 玩家勾选的主动技能路径（Phase C 重构：原「增益」改名「技能」）

# T23：状态定义资源化（StatusDef：base/element/name/icon/decay/desc），定义表已迁至 StatusSystem（2026-08-09）

# Phase C 主动增益运行时：SymbolData -> 剩余回合数（本房内有效，进房清空）
var player_buffs: Dictionary = {}

# 消耗品运行时（战斗中主动使用）
var consumable_slots: Array[Dictionary] = []          # 消耗品腰带实例：[{path, item_id, charges, uid}]，上限 CONSUMABLE_CAP，允许同类重复占格
var locked_consumable_slot: int = -1                  # 天平审判官 P2：律法惩罚锁定的腰带格（-1 = 未锁定；回合开始复位）
var _consumable_uid := 0                   # 腰带格唯一 id 计数器（卖出/使用精准定位，避免同类重复撞 key）
# 4 格子（2x2）由 HUD 自管（hud.consumable_cells），controller 不再持有引用
var assault_next_spin: int = 1            # 强袭药剂：下次转轮伤害倍率（1=正常）
var room_element_mult: Dictionary = {}    # 元素精华（消耗品）：本房间内 元素 → 强制克制倍率（新房间清零）

# 玩家状态
var player_hp: int = int(BALANCE.player_hp_base)
var player_hp_max: int = int(BALANCE.player_hp_base)
var gold: int = int(BALANCE.starting_gold)   # 局内金币起始值（单一真源 balance_config.tres）
var player_shield = 0
# W14-E1（2026-12-09）：本 SPIN 的元素守护候选（none/fire/ice/poison/light/dark）。
# 只写状态，不改伤害；倍率消费在 E2。begin_spin / 新回合 / 敌方行动结束清空。
var ward_element: String = "none"

# 敌人 / 房间状态
var room_index = 0
var enemy_name = "敌人"
var enemy_hp = 120
var enemy_hp_max = 120
var enemy_armor_max = 0                # 护甲上限（扁平池；来自 RoomData.armor × ante，BOSS 机制可成长）
var enemy_armor = 0                    # 当前护甲：伤害先破甲后掉血；0 = 无护甲
var mirror_dmg_mult: float = 1.0       # 迷面诡匠镜面夺盾的无盾兜底：下回合伤害乘区（一次性）
# 阶段 2（2026-12-14）：反噬同符号代价占玩家 maxHP 的比例。默认 2%，
# 亵渎书吏在 gimmick on_room_start 写 3%；每房复位，不污染其它反噬房源。
var backlash_hp_pct: float = 0.02
# W7/R2（2026-12-07）：回退房（无 intent_cycle）「基线直接攻击被机制改成非攻击」的只读计数。
# 只由 IntentDirector.finalize 累加，每房清零；不改行为，ACT2M 组 F 据此收敛回退房。
var fallback_attack_to_nonattack_overrides := 0
var enemy_atk = 14
# N-03（2026-11-21）：本回合只读伤害分解账本。结算层顺带产出，HUD/测试只读，不重算、不反写数值。
var damage_preview = DAMAGE_PREVIEW.new()
# T4（2026-11-24）：统一伤害表现事件账本。结算层记录真实 before/after，表现层只读回放。
var damage_ledger := DamageLedger.new()
# N-04（2026-11-21）：演出快速跳过标志。仅压缩 _present_turn 的等待，不改结算/RNG；
# 玩家演出中按回车置位（每次结算开始自动清零）。
var presentation_skip: bool = false
var _interf_resist_rf := 1.0             # T20：抗扰减免系数（干扰类意图权重 × 此值，_start_room 计算）
var enemy_status: Dictionary = {}      # status_type(str) -> 叠加层数(int)
# 2026-11-16 DoT 相位：结算中/敌人回合新挂的层，本回合敌人回合末不 tick，下一回合起才结算。
# 与玩家侧 debuff 的 turn_resolved/before_spin 规则对称；层数本身立即落在 enemy_status 供减攻/牌谱/HUD 当轮读取。
var enemy_status_pending: Dictionary = {}
var enemy_intent: Dictionary = {}      # 当前敌人意图 {"data": IntentData, "type": id, "value": N}（SPIN 后执行），空字典表示已执行/未定
var enemy_element: String = "none"     # 敌人属性元素（用于单向克制：玩家符号元素 → 敌人元素）
var pending_jam_reel = -1              # 敌人注废 → 下一轮强制废铁列索引（-1 无）
var pending_lock_reel = -1             # 敌人锁轮 → 下一轮该列固定为当前符号（-1 无）
var pending_chaos = false              # 敌人乱权 → 下一轮权重削弱优势符号（W3 起语义=scramble 原地污染）
var pending_auto_stop = false          # 敌人夺轮（auto_stop）→ 旧逐列全停语义；W3 起仅作 steal 的兼容镜像
# —— W3（2026-12-06）：轻量干扰统一状态 ——
var pending_steal_reel = -1            # 夺轮目标列（单列第 2 跳 forced；-1 无）
var lock_cols: Array[int] = []         # 本轮锁轮列：基础收益有效、组合无效（begin_spin 记录，evaluate 读取）
var pending_interf_types: Array[String] = []   # 本回合已置位的干扰类型（禁搭校验/诊断用）
# —— W4（2026-12-06）：重型干扰（同调/混乱）——
# 生命周期沿用 W3：宣告拍置位 → 下一回合 SPIN 生效 → 敌人行动开始时清除。
# 同调的清除点必须是「敌人行动开始」而不是 finish_spin：免费重转属于同一行动回合，同样受限。
var pending_attune := false            # 同调：下一回合仅「有效三连」完整生效（失谐则本轮收益全废）
var pending_confuse_reel = -1          # 混乱目标列（宣告期定列 / 机制指定；-1 无）
var confused_cols: Array[int] = []     # 本轮实际混乱列（由 pending_confuse_reel 派生；结算/HUD 读取，最多一列）
var enemy_stunned := 0                 # 2026-11-12 Step 2：敌人下一次行动失效（裂石像破甲窗口），由 EnemySystem 消耗
# W6（2026-12-06）：敌人侧易伤（余烬傀儡「失衡」）。口径复用 DebuffSystem.VULNERABLE_TAKEN_MULT（承伤 +25%），
# 结算点 = apply_enemy_damage 唯一入口；按玩家回合递减（触发当回合生效，下一回合末归零）。
var enemy_vulnerable_turns := 0
# 阶段 1（2026-12-14）：敌人侧易伤倍率参数化。默认沿用 +25%；余烬傀儡改 +30% 时由
# 它的 gimmick on_room_start 覆盖，不影响坍缩星核等其它敌人。
var enemy_vulnerable_taken_mult := 1.25
# 阶段 1 §3.7：每三拍直接攻击规则的运行时契约违规记录（只报不拦；ACT1 契约测试要求为空）。
var rhythm_violations: Array[String] = []
# 阶段 1 §3.5：三列可操作底线违规记录（只报不拦；ACT1 契约测试要求为空）。
var operable_violations: Array[String] = []
var turn_damage_elems: Array[String] = []   # 2026-11-12 Step 2：本回合实际造成伤害的元素（余烬傀儡等元素触发读取）
var turn_damage_non_fire := false           # W6：本回合是否造成过非火伤害（余烬傀儡失衡触发，含 none 元素）
# —— 2026-11-12 Step 3：普通怪机制通用支撑（全部确定性，不消耗 RNG）——
var turn_resolved := false             # 本回合是否已进入结算（debuff 计时区分「转轮前/后施加」）
var last_enemy_intent: Dictionary = {} # 上一次敌人实际执行的意图（虚空低语者/回响复制用）
var enemy_extra_attacks: Array = []    # 本次行动追加攻击 [{"value": int, "poison": int}]，执行后清空
var enemy_attack_poison := 0           # 本次行动命中后附加给玩家的毒层数，执行后清空
var enemy_attack_pierce_pct := 0.0     # 本次行动按比例穿透护盾（圣辉游侠），执行后清空
var enemy_self_damage_after := 0       # 本次行动结束后自损 HP（湮灭使徒），执行后清空
# 净化完全走消耗品（净化药剂·charges 用尽即移出腰带），不再有"净化上限/净化次数"局内缓存

# M6 护符被动（整局生效，_apply_charms 在 _confirm_loadout 结算）
var charm_power_bonus: int = 0         # 锋锐护符：本局所有伤害符号 +N
var charm_room_shield: int = 0         # 守望护符：每房开局护盾 +N
var charm_shield_trickle: int = 0      # 守备护符：每回合护盾涓流（整局生效，见 §8）
var charm_heal_trickle: int = 0       # 回春护符：每回合回复（与瞬回药剂互补）
var charm_interf_resist: int = 0       # 抗扰护符：本局敌人干扰概率降低（等效抗扰等级）
# 净化完全走消耗品，「丰沛护符·净化上限」机制已废除（charm_purify_bonus 字段随之删除，purify_charm.tres 已删除）

var charm_damage_mult: float = 1.0      # Phase G v2.0：护符全局乘区，默认 ×1.0
var charm_dot_reduce: int = 0            # 2026-08-09 蚀毒壁垒护符：玩家侧挂毒量每回合 -N（acid_bomb 系 BOSS 读取）
var deprived_level: int = 0              # 无名虚空（emotional_vacuum）：装备剥夺开关——0=正常 / 1=护符禁 / 2=护符+技能禁（聚合层消费点读取）
# T2 护符三项缺口（2026-08-07 落地，BOSS 克制矩阵 §59/§60/§62）：
var charm_pierce_chance: float = 0.0    # 破甲护符：非穿透伤害符号直击 HP（穿透护甲）概率 0~1
var charm_element_boost: float = 0.0    # 元素优势护符：克制倍率额外加成（×1.5 → ×1.5+boost，仅克制时）
var charm_status_boost: float = 1.0     # 状态护符：灼烧/霜冻/毒 DoT 伤害倍率
# BOSS 信物（12 个 epic 稀有护符，2026-08-14，见 docs/BOSS信物_设计方案.md）：
var charm_thorns: float = 0.0           # 石屑之心：敌人攻击反弹比例（0.2 = 反弹 20%）
var charm_dot_amp: int = 0              # 毒腺囊：你给敌人挂的 DoT 层数 +N
var charm_free_reroll: int = 0          # 迷宫回声：每房间歇期免费货架刷新次数
# T3-J3（2026-11-28）：本局免费重转共享预算，三种道具（卷轴/赦免令/重铸风暴）共用。
# 只在新一局重置；不按房间/商店/战斗刷新，也不影响商店货架刷新。
var free_spin_budget: int = 2
# T3-J4（2026-11-28）：本房是否已使用过治疗消耗品（所有治疗消耗品共享一次）。
# 只约束消耗品治疗；技能治疗、回路、护符、营地、Boss 剧情恢复不读本标记。
var heal_consumable_used_this_room := false
var charm_first_hit: float = 1.0        # 碎片王冠：每回合首个伤害符号倍率（1.5 = ×1.5）
var _turn_hit_used := false             # 碎片王冠：本回合是否已吃过首击加成（evaluate 重置）

# 护符明细（2026-11-16 第二步）：整备时每个护符一条，供战斗表现按「是哪个护符在起作用」高亮。
# 聚合字段（charm_damage_mult 等）仍是结算唯一口径；这里只做归因，不参与任何计算。
var charm_breakdown: Array = []   # [{path, effect, value, mult, downside_effect}]

# 表现信号 → 会响应该信号的护符效果类型。
const CHARM_SIGNAL_EFFECTS := {
	"defense": ["shield", "heal", "room_shield"],
	"damage": ["damage_mult", "damage_bonus", "element_boost", "armor_pierce", "first_hit"],
	"status": ["status_boost", "dot_amp"],
	"thorns": ["thorns"],
}


func charm_paths_for_signal(signal_key: String) -> Array:
	var want: Array = CHARM_SIGNAL_EFFECTS.get(signal_key, [])
	var out: Array = []
	if want.is_empty():
		return out
	for e in charm_breakdown:
		if want.has(String(e.get("effect", ""))):
			out.append(String(e.get("path", "")))
	return out

# 流程状态（enum 化：原字符串字面量易拼错且无编译期检查）
enum FlowState { PLAYING, WON, LOST }
var game_state: FlowState = FlowState.PLAYING
var peaceful_win := false              # 勇者的阴影 P3：和解通关标志（_start_room 复位；spin 流程检测早退）
var turn_count = 1

# M-02b：章节头（每幕首个战斗房前显示一次）。线性模式由进房流程按幕号触发。
var _chapter_intro: ChapterIntro = null  # 章节头覆盖屏（挂 hud）
var _chapter_shown_acts: Dictionary = {}  # act -> true，跨局由 _reset_run_state 清空
var _chapter_pending_next_idx: int = -1  # 章节头确认后要进入的房间下标；-1 = 无待办
# 体验单（2026-12-10）：锻魂选择的关屏横幅每幕只出现一次（act -> true）。
# 只影响 HUD 表现，不参与结算；跨局由 _reset_run_state 清空。
var _boon_banner_acts: Dictionary = {}
# 体验单（2026-12-10）：本局已结算的战斗数（存档 battle_fought 字段；胜利结算时 +1）。
var battles_fought: int = 0
# 体验单（2026-12-10）B 组：房间节点状态机（run_node_mode=true 时随新局创建；关闭时为 null）。
# 本单只落数据层，不参与 ROOMS / 流程推进；存档经 run_save 的 nodes / pending_candidates 字段。
var run_nodes = null
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
# 事件系统段 3：唯一事件入口（EventRuntime）。旧 give/get 事件池已退役。
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")
# 测试/探针覆盖开关（null = 跟随 BALANCE.run_node_mode）。BALANCE 是 const 资源，
# 运行期直接改它的属性在 GDScript 里不可靠（每次访问可能是副本），故提供显式覆盖位。
var node_mode_override = null


# 节点模式是否启用（唯一判定入口：开局建节点、读档分支、流程接线都走这里）。
# 现有 191 个测试/探针按线性 ROOMS 编写；门禁用 SEEK_DEAD_LEGACY_NODES=1 显式保留旧口径，
# 节点模式由专门的契约套件（node_mode_flow / node_fork_ui / node_shop_room）覆盖。
# 真机与未设置该环境变量的进程始终跟随 BALANCE.run_node_mode。
func node_mode_enabled() -> bool:
	if node_mode_override != null:
		return bool(node_mode_override)
	if OS.get_environment("SEEK_DEAD_LEGACY_NODES") == "1":
		return false
	return bool(BALANCE.run_node_mode)
# 读档恢复期间为 true：_start_room 进房前的自动存档被跳过，避免刚读出的档被覆盖成同一时刻的副本。
var _run_save_loading: bool = false

# M4 本局（Run）加成层（run_symbol_bonus / run_power_bonus / run_shield_next）已抽至
# RewardSystem（步骤4，见 _reward_system）；reward_choices / reward_is_boss 仍由本 controller 持有（HUD 直读写）
var reward_choices: Array = []         # 当前展示的 3 个奖励
var reward_is_boss: bool = false       # 当前奖励是否来自 Boss 房（选完开新局）
# 战后三选一重构 P3：本局已获元素构筑奖励计数（fire/ice/…），供 BuildState 推导标签；每局清零
var element_affinity: Dictionary = {}
# P1-B：本局牌谱参数覆盖（pattern_id -> {param: delta}），由 rule_mod 奖励写入，
# PatternEffects.apply 每回合读；不修改共享 .tres，随新局清零。
var pattern_param_overrides: Dictionary = {}
# P1-C：本局滚轴操控（由 reel_control 奖励授予，如 {"snap":true}），
# 与技艺里的同名能力共用查询接口；随新局清零。
var reel_controls: Dictionary = {}
var triple_tempo_pending: bool = false
# P1.1②：本局符号效果覆盖（symbol_path -> {"status"/"crit"/"crit_chance"/"power": delta}），
# 由 symbol_effect_bonus 奖励写入；build_pool 重建聚合 map 后重新应用，随新局清零。
var symbol_effect_overrides: Dictionary = {}
# L2-E 本局收集品框架：遗物栏（BOSS 信物）——拥有即生效、不占护符槽、每局清零。
# 与 meta["owned_charms"]（跨局图鉴）分离：图鉴仍跨局，增益只在本局。
var run_relics: Array[String] = []
# 2026-12-13 单槽：已占用时新 BOSS 遗物等待二选一（保留/替换）；空串表示无待决。
var pending_boss_relic := ""
# S7/S12 商店状态（shop_offers / paid_price）已抽至 ShopSystem（步骤3，见 _shop_system）

# M5 元进度（铁砧锻造 + 存档持久化，跨局保留）
# 已退役键（元进度三选一退化为仅 anvil）：weapon_upgrades / weapon_base_bonus / weapon_hit_bonus / charm_upgrades / interference_resist / first_clears
var meta: Dictionary = {"anvil_points": 0, "owned_weapons": [], "owned_charms": [], "owned_consumables": [], "owned_skills": [], "anvil_pity": 0, "collection_milestones": [], "item_sources": {}, "career": {"unlocked": [], "bosses": []}, "codex": {}, "forge_styles": {}}
const ANVIL_SAVE_KEY := "anvil_meta"   # 铁砧元进度存于 SaveSystem.lobby_data
var _meta_store                        # 存档子系统 MetaStore（步骤1抽出；_ready 实例化并注入 self + meta）
var _unlock_system                     # P0-2：武器/常规护符渐进解锁子系统（UnlockSystem，无 class_name）
var _career                            # G6-01：生涯成就子系统 CareerSystem（只读局内事件，跨局记录）
var _run_summary                      # G6-03：局末路线总结（只读本局状态，不写存档）
var _codex                            # G6-04：图鉴详情与跨局使用统计
var _forge_styles                     # G6-05：4 把武器的横向铸式（整备选择，有得有失）
var _trim                             # G7-B B1：主动减带（符号精简 / 技能卸除，每幕 1 次，只改本局状态）
var _shop_system                       # 商店子系统 ShopSystem（步骤3抽出；_ready 实例化并注入 self）
var _camp_offers: Array = []           # G2-01：营地补给货架（休整后一次性购买）
# M-02a：线性营地只结算一次的守卫 + 当前营地房索引（营地是非战斗节点）。
var _linear_camp_idx: int = -1
var _linear_camp_done: bool = false
# T0-1：本次营地授予的「整理机会」是否仍在次数池中且尚未被整理消耗。
# 休整/继续（含取消整理后休整/继续）时若仍为 true 必须回收，避免二选一变成「回血后再整理」。
# 与玩家自有次数隔离：只回收本次 grant(1) 的这一份，不碰其他来源的剩余次数。
var _linear_camp_op_granted: bool = false
# 新版 M-02a：宝箱/事件只结算一次的守卫。
var _linear_special_idx: int = -1
var _linear_special_done: bool = false
var _linear_events_used: Array = []   # 段 3：线性模式已结算事件（跨幕；放弃不记）
# 体验单（2026-12-11）D 组：商店房（进入开货架 → 离开推进节点；不进战斗）。
var _linear_shop_idx: int = -1
var _linear_shop_done: bool = false
var _reward_system                     # 奖励子系统 RewardSystem（步骤4抽出；_ready 实例化并注入 self）
var _post_battle                       # M1 战后成长三槽 PostBattleSystem（补给/构筑/成长队列）
var _loadout_system                    # 整备子系统 LoadoutSystem（步骤5抽出；_ready 实例化并注入 self）
var _synergy_system                    # 装备共鸣系统 SynergySystem（方案 B 配套；_ready 实例化并注入 self）
var growth                             # M2-01 角色历练与技艺（经验/等级/三选一技艺；每局清零）
var _weapon_awakening                     # Sprint 2B：R3 武器觉醒与 R4 神铸子系统（WeaponAwakening）
var mastery                            # M2-02 武器熟练 R1–R4 与铭印（锋铸/调律；每局清零）
# 2026-11-15：双武器槽的通用数值成长（锋铸/校准/暴虐）。换装立即继承，整局不重置。
var weapon_slots
# 2026-11-15 转轮凑牌：牌谱系统（装备解锁集 + 优先级）。Step 2 起效果真正生效。
var _pattern_system
# T3-3 C 轮（2026-11-25）：上一 SPIN 的只读结算快照（evaluate 内 duplicate(true) 写入）。
# 唯一写入点是 combat_system.evaluate()；组合面板等只读消费者不得写入。
var last_settlement_acc: Dictionary = {}
var circuit_system                     # G4 本局回路系统（2槽/触发限制/来源日志；与装备牌谱分开）
var machine_summary                    # G7-4 统一机器摘要（整备/换装/战后/局末同一口径；纯查询）
var onboarding                         # G7-5 新手引导与辅助选项（首局四件事 + 辅助来源标注）
var readability                        # P1 目押可读性原型（速度/预览/视觉落点/缓冲/反馈；不改数值）
var _telemetry                         # M1-06 局内遥测（内存计数，不落盘/不吃随机；每局清零）
var _journal                           # G5 工具：自动记录客观项（只读；导出包/--runlog 才落盘）

# 仅 1 行 3 格。特殊符号需 3 同才触发；普通符号单颗即结算，出现 n 次 ×n。
var PAYLINES = [
	[[0,0],[1,0],[2,0]],
]

# —— P1：只读状态快照（HUD 渲染只从此读，不再直读下方私有字段）——
# 性能优化（2026-08-14）：快照缓存 + 显式置脏——每次访问重建会在转轮旋转热路径
# （_refresh_cell 每跳每列多次读 state）产生每秒数百次 BattleState 分配；现改为
# 写入方在语义函数末尾调用 invalidate_state()（读取方 _refresh_meta 前置脏兜底，
# 防未来新增 gimmick 直写字段漏网），热路径纯命中缓存。
var _state_cache: BattleState = null
var _state_dirty := true

var state: BattleState:
	get:
		if _state_dirty:
			_state_cache = _build_state()
			_state_dirty = false
		return _state_cache

func invalidate_state() -> void:
	_state_dirty = true

func _build_state() -> BattleState:
	return BattleState.build(self)   # P2：快照构建迁至 BattleState.build（数据类自带工厂）



const BATTLE_HUD = preload("res://scenes/ui/battle_hud.tscn")
var hud: BattleHud
var reel_system: ReelSystem             # 2026-08-09 拆分：转轮带/旋转/按停逻辑（reel_system.gd）
var bgm_system: BgmSystem              # 2026-11-23：战斗 BGM（单曲循环+淡入淡出，bgm_system.gd）
var combat: CombatSystem                # 2026-08-09 拆分：回合结算/符号贡献/敌我攻防（combat_system.gd）
var charm_effects                       # Sprint 1A：护符/Boss 遗物事件钩子（charm_effect_system.gd，preload 实例化）
var status_system: StatusSystem         # 2026-08-09 拆分：意图/状态定义与查询（status_system.gd）
var intent_director                    # W2（2026-12-06）：意图调度器（不注册 class_name；preload(...).new(self)）
var intent_history: Array[String] = []  # W2：实际输出意图类型历史（只读诊断；由调度器持有引用）
var debuffs                             # 2026-11-12 Step 1：玩家侧共用减益模块（debuff_system.gd；怪物经 apply_debuff 施加）
var consumable_system: ConsumableSystem # 2026-08-09 拆分：消耗品使用/效果分发（consumable_system.gd）
var enemy_system: EnemySystem           # 2026-08-09 拆分：敌人回合/意图执行（enemy_system.gd）
var run_setup                         # P2 架构还债（2026-08-24）：对局构建/BOSS 抽取/ante 曲线（run_setup.gd，preload 实例化）
var room_flow                         # P2 架构还债（2026-08-24）：房间推进/间歇态/元进度/铁砧编排（room_flow.gd）
var turn_flow                         # P2 架构还债（2026-08-24）：SPIN 主流程/回合开始/免费重转/和解（turn_flow.gd）

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	run_setup = preload("res://scripts/battle/run_setup.gd").new(self)   # 须先于 ALL_ROOMS 扫描（_sort_rooms 依赖）
	# Phase D：文件夹自动扫描内容池（替代手写路径数组）。必须在构建整备界面之前完成。
	# 扫描返回未泛型 Array，经 assign() 显式转为泛型（元素逐一校验）。
	WEAPON_POOL.assign(ResourceScan.scan_paths("res://resources/weapon_templates/"))
	ITEM_POOL.assign(ResourceScan.scan_paths("res://resources/charms/") + ResourceScan.scan_paths("res://resources/consumables/"))
	SKILL_POOL.assign(ResourceScan.scan_paths("res://resources/skills/"))
	ALL_ROOMS.assign(_sort_rooms(ResourceScan.scan_resources("res://resources/rooms/", "RoomData")))
	for r in ALL_ROOMS:
		if not ElementCounter.is_valid_element(r.element):
			push_warning("房间 %s 元素非法：%s" % [r.name, r.element])   # 启动即暴露错字，防战斗中才发现
	REWARD_POOL.assign(ResourceScan.scan_resources("res://resources/rewards/", "RewardData"))
	ELITE_REWARD_POOL.assign(ResourceScan.scan_resources("res://resources/rewards/elite/", "RewardData"))
	_apply_demo_filters()   # M4-01：demo 开关只收窄池，必须在 seed_default_owned / build_all 之前
	# 导出构建防御：池为空即告警（防 ResourceScan 回归导致导出内容缺失——2026-08-10 修复）
	if OS.has_feature("template") and WEAPON_POOL.is_empty():
		push_warning("导出构建：武器池为空——资源扫描可能失效，请检查 ResourceScan")
	if OS.has_feature("template") and ALL_ROOMS.is_empty():
		push_warning("导出构建：房间池为空——资源扫描可能失效，请检查 ResourceScan")
	hud = BATTLE_HUD.instantiate()
	add_child(hud)
	hud.controller = self
	# M-02b：章节头覆盖屏（挂 hud，默认隐藏；确认回调推进跨幕流程）
	_chapter_intro = CHAPTER_INTRO_SCENE.instantiate()
	_chapter_intro.controller = self
	hud.add_child(_chapter_intro)
	_chapter_intro.continue_requested.connect(_on_chapter_intro_continued)
	_chapter_intro.boon_chosen.connect(_on_chapter_intro_boon_chosen)
	_meta_store = preload("res://scripts/systems/meta_store.gd").new(self, meta)
	_shop_system = preload("res://scripts/systems/shop_system.gd").new(self)
	_reward_system = preload("res://scripts/systems/reward_system.gd").new(self)
	_post_battle = preload("res://scripts/systems/post_battle_system.gd").new(self)
	_loadout_system = preload("res://scripts/systems/loadout_system.gd").new(self)
	_synergy_system = preload("res://scripts/systems/synergy_system.gd").new(self)
	growth = preload("res://scripts/systems/growth_system.gd").new(self)
	mastery = preload("res://scripts/systems/weapon_mastery.gd").new(self)
	weapon_slots = preload("res://scripts/systems/weapon_slot_growth.gd").new()
	_weapon_awakening = preload("res://scripts/systems/weapon_awakening.gd").new(self)
	_pattern_system = _load_pattern_system()
	# G4-2：本局回路系统（装备牌谱之外的第二层，最多2槽，按事件触发）
	circuit_system = CircuitSystem.new(self)
	# I7 GAP2（2026-11-30）：回路仓库/装备随 lobby_data.json 持久化；读档只修正非法状态，不写生产数值。
	circuit_system.load_from_lobby()
	circuit_system.persist_enabled = true
	# T3-K K5（2026-11-30）：首遇导览集合（纯 UI/图鉴用途，不参与伤害/血量/意图抽取/奖励/难度）。
	# G7-4：统一机器摘要（纯查询，需在子系统注入后创建）
	machine_summary = MachineSummary.new(self)
	# G7-5：新手引导与辅助选项
	onboarding = OnboardingAssist.new(self)
	# G0-02：物品 tooltip 读取运行时武器状态（锋铸后的真实攻击 / R 等级 / 铭印），
	# 静态生成器不持有 controller，由这里注入；共享 .tres 不被修改。
	ItemTooltip.weapon_state_provider = _weapon_tooltip_state
	ItemTooltip.act_provider = _tooltip_current_act
	# P1：可读性预设须先于 ReelSystem（速度由它提供）
	readability = preload("res://scripts/systems/readability_system.gd").new(self)
	# 2026-08-09 拆分：转轮系统独立（ReelSystem）
	reel_system = ReelSystem.new(self)
	bgm_system = BgmSystem.new(self)   # 2026-11-23：BGM 系统（进入战斗房时启动）
	combat = CombatSystem.new(self)
	status_system = StatusSystem.new(self)
	# W2（2026-12-06）：意图调度器——固定短循环 + 覆写白名单 + 强化拍兜底 + 连续非攻击约束。
	intent_director = preload("res://scripts/battle/intent_director.gd").new(self)
	debuffs = preload("res://scripts/battle/debuff_system.gd").new()   # Step 1：玩家侧减益（不注册全局 class_name，避免 headless 类缓存）
	consumable_system = ConsumableSystem.new(self)
	enemy_system = EnemySystem.new(self)
	room_flow = preload("res://scripts/battle/room_flow.gd").new(self)
	turn_flow = preload("res://scripts/battle/turn_flow.gd").new(self)
	charm_effects = preload("res://scripts/battle/charm_effect_system.gd").new(self)   # Sprint 1A：护符/遗物钩子
	_telemetry = preload("res://scripts/systems/run_telemetry.gd").new()
	_journal = preload("res://scripts/systems/run_journal.gd").new(self)   # G5 工具：局内自动记录
	_meta_store.load_meta()
	_meta_store.sanitize_owned()   # 自愈：清洗历史上误写入 owned_* 的非本类路径（如技能）
	_meta_store.seed_default_owned()
	_career = preload("res://scripts/systems/career_system.gd").new(self)   # G6-01：生涯成就（只读事件，不改数值）
	_unlock_system = preload("res://scripts/systems/unlock_system.gd").new(self)
	_unlock_system.initialize(bool(_meta_store.had_save_on_load))
	_meta_store.save_meta()
	_run_summary = preload("res://scripts/systems/run_summary.gd").new(self)   # G6-03：局末路线总结
	_codex = preload("res://scripts/systems/codex_system.gd").new(self)   # G6-04：图鉴详情（只读资源 + meta 统计）
	_forge_styles = preload("res://scripts/systems/forge_style_system.gd").new(self)   # G6-05：铸式（整备选择，运行时修正）
	_trim = preload("res://scripts/systems/strip_trim_system.gd").new(self)   # G7-B B1：主动减带（每幕 1 次）
	hud.build_all()   # P2：HUD 自构建全部界面（build_all 内部调各 _build_* + _show_loadout_screen），controller 不再戳私有构建方法
	if hud.get("loadout_screen") != null:
		hud.loadout_screen.lock_info_provider = Callable(_unlock_system, "lock_info")
	# P2：HUD 意图信号 → controller 处理器（HUD 不再调用 controller 私有方法）
	hud.spin_requested.connect(_on_spin_button_pressed)
	hud.reel_clicked.connect(_on_reel_clicked)
	hud.buy_requested.connect(_on_shop_buy_pressed)
	hud.buy_replace_requested.connect(_on_shop_buy_replace_pressed)
	hud.sell_requested.connect(_on_shop_sell_pressed)
	hud.shop_reroll_requested.connect(_on_shop_reroll_pressed)
	hud.reward_chosen.connect(_on_reward_chosen)
	hud.post_battle_growth_chosen.connect(_on_post_battle_growth_chosen)
	hud.loot_offer_chosen.connect(_on_loot_offer_chosen)
	hud.loot_offer_reroll_requested.connect(_on_loot_offer_reroll)
	hud.loot_offer_lock_toggled.connect(_on_loot_offer_lock_toggled)
	hud.loot_offer_skip_requested.connect(_on_loot_offer_skip)
	hud.post_battle_defer_requested.connect(_on_post_battle_defer)
	hud.boss_reward_chosen.connect(_on_boss_reward_chosen)
	hud.reward_skip_requested.connect(_on_reward_skip_pressed)
	hud.next_room_requested.connect(_on_next_room_pressed)
	hud.node_choice_confirmed.connect(_on_node_choice_confirmed)
	hud.node_fixed_confirmed.connect(_on_node_fixed_confirmed)
	hud.card_toggled.connect(_loadout_system.on_card_toggled)
	hud.meta_choice_chosen.connect(_on_meta_choice_chosen)
	hud.career_unlock_chosen.connect(_on_career_unlock_chosen)
	hud.overlay_button_pressed.connect(_on_overlay_button_pressed)
	hud.consumable_used.connect(_on_consumable_pressed)
	hud.shop_leave_requested.connect(_on_shop_leave_pressed)
	hud.meta_screen.back_to_loadout_requested.connect(_on_anvil_back_pressed)


# M4-01：ACT1 Demo 内容收窄（关闭时零影响）。只过滤池，不删除存档已有内容。
# 白名单覆盖 ACT1 全量敌人/装备；ACT1 四 BOSS 主题武器里不在白名单的（如 flame_staff）在奖励候选处再过滤。
func demo_active() -> bool:
	return demo_config.is_active()

func _apply_demo_filters() -> void:
	if not demo_config.is_active():
		return
	WEAPON_POOL.assign(demo_config.filter_weapons(WEAPON_POOL))
	ITEM_POOL.assign(demo_config.filter_items(ITEM_POOL))
	SKILL_POOL.assign(demo_config.filter_skills(SKILL_POOL))
	if demo_config.act_only:
		var act1_rooms: Array[RoomData] = []
		for r in ALL_ROOMS:
			if not r.final_boss and int(r.act) == 1:
				act1_rooms.append(r)
		ALL_ROOMS.assign(act1_rooms)
	# 启动日志：试玩包 / 编辑器里一眼确认白名单已生效，也便于按日志定位试玩反馈
	Debug.log("◆ ACT1 DEMO 模式：武器 %d / 技能 %d / 道具 %d / 房间 %d%s" % [
		WEAPON_POOL.size(), SKILL_POOL.size(), ITEM_POOL.size(), ALL_ROOMS.size(),
		"（仅 ACT1，不含真·最终）" if demo_config.act_only else "（全幕）"])

func _build_pool(loadout: Array) -> void:
	reel_system.build_pool(loadout)   # P2 架构还债（2026-08-24）：池构建迁 ReelSystem（池/带子/落子同域）
	_sync_pattern_source_meta()       # 转轮凑牌 Step 2：牌谱判定用的来源类别与元素


# 符号「有效元素」解析已随池构建迁 reel_system.eff_element（唯一调用方是建池本身）。


# ---------------------------------------------------------------------------
# 房奖励 / BOSS 战利品 / 清房推进 / 元进度确认：已迁 RoomFlow（P2 架构还债，2026-08-24）——单行转发。
# ---------------------------------------------------------------------------
func _on_reward_chosen(id: String, index: int = -1) -> void:
	if _telemetry != null:
		_telemetry.on_reward_pick(id)   # M1-06：奖励选择率
	# M1-01：满双武器时武器奖励不再被隐藏——卡片展示前已定具体武器，选择后走替换弹层
	if id == "weapon":
		var payload: Dictionary = _reward_system.payload_at(index)
		var p: String = String(payload.get("path", ""))
		if p != "" and not selected_loadout.has(p) and selected_loadout.size() >= _loadout_system.cat_cap("weapon"):
			hud.request_weapon_replace("胜利奖励：替换武器", _weapon_info(p), func(old_path: String) -> void:
				_apply_reward_weapon_replace(p, old_path), p)
			return
	room_flow.finish_room(func(): _reward_system.apply_reward(id, index), reward_is_boss)


# 武器奖励替换：旧武器回收藏（本局卸下），新武器进槽并入图鉴；替换即消耗本次奖励
func _apply_reward_weapon_replace(p: String, old_path: String) -> void:
	if p == "" or not selected_loadout.has(old_path) or selected_loadout.has(p):
		room_flow.finish_room(Callable(), reward_is_boss)
		return
	var old_name = _shop_name(old_path, "weapon")
	var slot: int = selected_loadout.find(old_path)
	if slot < 0 or not replace_weapon_at_slot(slot, p):
		room_flow.finish_room(Callable(), reward_is_boss)
		return
	_reward_system.remember_weapon(p)
	if _telemetry != null:
		_telemetry.on_weapon_swap()
	if _journal != null:
		_journal.note_weapon_change(String(old_name), _shop_name(p, "weapon"), "奖励")
	_build_pool(selected_loadout)
	hud._log("奖励替换：%s → %s" % [old_name, _shop_name(p, "weapon")])
	room_flow.finish_room(Callable(), reward_is_boss)


# 新武器摘要（商店替换 / 奖励替换 / BOSS 战利品共用）
# G0-02：攻击显示锋铸后的真实值；G6-05：再叠加铸式修正。R 等级 / 熟练 / 铭印与转轮带使用同一份运行时状态。
# 牌谱判定用的来源元数据：武器 id → 元素；技能符号 → 元素（仅元数据，kind 由 "skill:" 前缀判定）。
# 只在池重建时刷新，结算路径不读它，所以不会改变既有伤害语义。
func _sync_pattern_source_meta() -> void:
	_source_element_map.clear()
	_weapon_data_by_id.clear()
	for path in selected_loadout:
		var wd: WeaponData = load(path)
		if wd == null:
			continue
		var wid: String = str(wd.resource_path).get_file().get_basename()
		_source_element_map[wid] = String(wd.element)
		_weapon_data_by_id[wid] = wd
	_skill_sym_kind.clear()
	for path in selected_skills:
		var sd = load(path)
		if sd == null or sd.symbol == null:
			continue
		_skill_sym_kind[String(sd.symbol.resource_path)] = String(sd.symbol.element)


# T3-1：按武器 id 取 WeaponData（未装备 / 非武器来源返回 null）。
# 供 combat_system._phase_migrated_status 读取 status_migrated / status_family / status_chance / status_stacks。
func weapon_data_by_id(id: String) -> WeaponData:
	return _weapon_data_by_id.get(id, null)


# 载入 resources/patterns 下的全部牌谱（Step 2 起 S01–S06 生效；后续扩展只加资源）。
func _load_pattern_system():
	var sys = preload("res://scripts/battle/pattern_system.gd").new()
	# 🔴 必须走 ResourceScan（ResourceLoader.list_directory）：导出构建中 DirAccess 对 res://
	# 只返回 .gd/.import，用 DirAccess + ends_with(".tres") 会让牌谱在导出包里全部丢失。
	for p in ResourceScan.scan_paths("res://resources/patterns"):
		var pd = load(p)
		if pd != null:
			sys.register(pd)
	return sys


# 装备路径 → 解锁标签。family_tags 同时给出原标签与 family: 前缀（S05/S06 用它解锁）。
func _pattern_tag_of(path: String) -> Array:
	var tags: Array = []
	var res = load(path)
	if res == null:
		return tags
	var fam = res.get("family_tags")
	if fam is Array:
		for t in fam:
			tags.append(String(t))
			tags.append("family:" + String(t))
	var e = res.get("element")
	# 注意：无元素武器的 element 就是 "none"，它同样是有效标签（W06 靠 element:none 解锁），
	# 不能像以前那样把 none 一并跳过。
	if e != null and String(e) != "":
		tags.append("element:" + String(e))
	return tags


# 当前装备路径所在的武器槽（0/1）；未装备返回 -1，绝不默认落到槽 0。
func slot_of(path: String) -> int:
	if path == "":
		return -1
	return selected_loadout.find(path)


func slot_forge(slot: int) -> int:
	return weapon_slots.count(slot, "forge") if weapon_slots != null else 0


func slot_calibrate(slot: int) -> int:
	return weapon_slots.count(slot, "calibrate") if weapon_slots != null else 0


func slot_tyrant(slot: int) -> int:
	return weapon_slots.count(slot, "tyrant") if weapon_slots != null else 0


func slot_total(slot: int) -> int:
	return weapon_slots.total(slot) if weapon_slots != null else 0


# 双武器槽的唯一替换入口：原位替换，槽位成长不变，旧武器的熟练与调律留在旧路径上。
# 所有来源（商店 / 营地 / 战利品 / 棋盘藏库 / 装备格）都必须走这里，
# 否则 erase + append 会把被换下的武器挪到数组末尾、导致槽位错乱与成长跟丢。
func replace_weapon_at_slot(slot: int, new_path: String) -> bool:
	if slot < 0 or slot >= selected_loadout.size() or new_path == "":
		return false
	if not (load(new_path) is WeaponData):
		return false
	if selected_loadout.has(new_path) and String(selected_loadout[slot]) != new_path:
		return false   # 已装备在另一个槽，不能重复装
	var old_path: String = String(selected_loadout[slot])
	if old_path == new_path:
		return true    # 幂等
	selected_loadout[slot] = new_path
	_build_pool(selected_loadout)
	invalidate_state()
	return true


# 假设把 path 放进 slot 之后的攻击 / 命中（只读，不写任何状态）。
# 替换预览、弹层与真实战斗共用这一个公式，避免「预览一套、战斗一套」。
# slot < 0 表示不假设任何槽（只算武器基础 + 横向铸式）。
func weapon_power_in_slot(path: String, slot: int) -> int:
	var res: WeaponData = load(path)
	if res == null:
		return 0
	var forge: int = weapon_slots.forge_bonus(slot, float(res.base_power)) if (weapon_slots != null and slot >= 0) else 0
	var style: int = _forge_styles.power_bonus(path) if _forge_styles != null else 0
	return int(res.base_power) + forge + style


func weapon_hit_in_slot(path: String, slot: int) -> float:
	var res: WeaponData = load(path)
	if res == null:
		return 1.0
	var delta: float = _forge_styles.hit_delta(path) if _forge_styles != null else 0.0
	if weapon_slots != null and slot >= 0:
		delta += weapon_slots.hit_bonus(slot)
	return clampf(float(res.hit_rate) + delta, 0.0, 1.0)


func weapon_power(path: String) -> int:
	return weapon_power_in_slot(path, slot_of(path))


func weapon_hit(path: String) -> float:
	return weapon_hit_in_slot(path, slot_of(path))


# 武器摘要：固定拆成「槽位锻造」与「武器专精」两段，避免把所有修正混在一行。
# assume_slot >= 0 时按「装进该槽」计算（替换弹层用），否则按当前所在槽。
func _weapon_info(p: String, assume_slot: int = -1) -> String:
	var res: WeaponData = load(p)
	if res == null:
		return "新武器：%s" % _shop_name(p, "weapon")
	var slot: int = assume_slot if assume_slot >= 0 else slot_of(p)
	var atk: int = weapon_power_in_slot(p, slot)
	var hit: float = weapon_hit_in_slot(p, slot)
	var head := "新武器：%s · %s · 攻%d · 命中%d%% · %s" % [
		res.weapon_name, res.rarity, atk, int(round(hit * 100.0)), ElementCounter.label(res.element)]
	# 槽位锻造：通用数值，跟槽位、换装继承
	var slot_txt: String = ""
	if weapon_slots != null and slot >= 0:
		slot_txt = String(weapon_slots.describe(slot))
	if slot_txt == "":
		slot_txt = "无（装入后从该槽继承）"
	elif slot >= 0:
		slot_txt += "（换装继承）"
	# 武器专精：熟练 / 调律 / 横向铸式，跟武器
	var spec: Array[String] = []
	if mastery != null:
		var prog: String = mastery.progress_text(p)
		if prog != "":
			spec.append(prog)
		var tune_n: int = mastery._tune_count(p)
		if tune_n > 0:
			spec.append("调律×%d" % tune_n)
	if _weapon_awakening != null:
		for line in _weapon_awakening.summary_lines(p):
			spec.append(line)
	var spec_txt: String = " · ".join(spec) if not spec.is_empty() else "无"
	var out := head + "\n槽位锻造：" + slot_txt + "\n武器专精：" + spec_txt
	if mastery != null:
		var target: int = mastery.catchup_target(p)
		var now: int = int(mastery.mastery.get(p, 0))
		if target > now:
			out += "\n追赶：熟练 %d → %d（有效清房每房 +1）" % [now, target]
	return out


func _item_source(loot_source: String = "") -> Dictionary:
	var d := {"act": current_act, "mode": "linear"}
	if loot_source != "":
		d["loot_source"] = loot_source
	if current_room != null:
		d["room"] = String(current_room.name)
		d["room_kind"] = String(current_room.kind)
	return d


# G2-01：替换预览的「旧武器卸下」行——只描述本局当前贡献；熟练/铭印按规则保留。

# G2-4：替换预览的「构筑得失」只读对比（旧武器 → 新武器）。
# 输出：新增/失去的装备牌谱、签名、元素覆盖；改造休眠由弹层的卸下说明覆盖（保留但暂停贡献）。
# 纯只读，不写任何状态；口径直接调 pattern_system.unlocked_patterns（与真实判定同源）。
func build_swap_build_diff(old_path: String, new_path: String) -> String:
	if old_path == "" or new_path == "" or _pattern_system == null:
		return ""
	var loadout_new: Array = selected_loadout.duplicate()
	var idx: int = loadout_new.find(old_path)
	if idx >= 0:
		loadout_new[idx] = new_path
	elif not loadout_new.has(new_path):
		loadout_new.append(new_path)
	return String(_pattern_diff_between(selected_loadout, loadout_new).get("text", ""))


# T3-L L5：两套配装的构筑得失（结构化 + 文案），唯一判定仍走 PatternSystem.unlocked_patterns。
# 返回 {gained_pat, lost_pat, gained_sig, lost_sig, gained_elem, lost_elem, text, loses_patterns}。
# 纯只读：不写状态、不消耗 RNG。
func _pattern_diff_between(old_loadout: Array, new_loadout: Array) -> Dictionary:
	var out := {
		"gained_pat": [], "lost_pat": [], "gained_sig": [], "lost_sig": [],
		"gained_elem": [], "lost_elem": [], "text": "", "loses_patterns": false,
	}
	if _pattern_system == null:
		return out
	var tag_cb := Callable(self, "_pattern_tag_of")
	# {id -> {name, is_sig}}，用 pattern 对象的 track 精确区分签名（不靠 id 前缀猜）
	var old_patterns: Dictionary = {}
	var new_patterns: Dictionary = {}
	for p in _pattern_system.unlocked_patterns(old_loadout, tag_cb):
		var ptrack: String = String(p.get("track")) if p.has_method("get") else ""
		old_patterns[String(p.id)] = {"name": String(p.name), "sig": ptrack == "signature"}
	for p in _pattern_system.unlocked_patterns(new_loadout, tag_cb):
		var ptrack: String = String(p.get("track")) if p.has_method("get") else ""
		new_patterns[String(p.id)] = {"name": String(p.name), "sig": ptrack == "signature"}
	var parts: Array[String] = []
	var gained_pat: Array[String] = []
	var lost_pat: Array[String] = []
	var gained_sig: Array[String] = []
	var lost_sig: Array[String] = []
	for pid in new_patterns:
		if old_patterns.has(pid):
			continue
		var label: String = String(new_patterns[pid]["name"])
		if bool(new_patterns[pid]["sig"]):
			gained_sig.append(label)
		else:
			gained_pat.append(label)
	for pid in old_patterns:
		if new_patterns.has(pid):
			continue
		var label: String = String(old_patterns[pid]["name"])
		if bool(old_patterns[pid]["sig"]):
			lost_sig.append(label)
		else:
			lost_pat.append(label)
	if not gained_pat.is_empty():
		parts.append("获得牌谱 " + "、".join(gained_pat))
	if not lost_pat.is_empty():
		parts.append("失去牌谱 " + "、".join(lost_pat))
	if not gained_sig.is_empty():
		parts.append("获得签名 " + "、".join(gained_sig))
	if not lost_sig.is_empty():
		parts.append("失去签名 " + "、".join(lost_sig))
	# 元素覆盖得失（显式差集，避免依赖 Array.difference 版本差异）
	var old_elems := _loadout_elements(old_loadout)
	var new_elems := _loadout_elements(new_loadout)
	var gained_e: Array[String] = []
	var lost_e: Array[String] = []
	for e in new_elems:
		if not old_elems.has(e):
			gained_e.append(e)
	for e in old_elems:
		if not new_elems.has(e):
			lost_e.append(e)
	if not gained_e.is_empty():
		parts.append("获得元素 " + "、".join(_elem_labels(gained_e)))
	if not lost_e.is_empty():
		parts.append("失去元素 " + "、".join(_elem_labels(lost_e)))
	out["gained_pat"] = gained_pat
	out["lost_pat"] = lost_pat
	out["gained_sig"] = gained_sig
	out["lost_sig"] = lost_sig
	out["gained_elem"] = gained_e
	out["lost_elem"] = lost_e
	out["text"] = "；".join(parts)
	# 「不可达」判定：替换后失去任何已解锁的牌谱/签名（只读差集，不是预测）。
	out["loses_patterns"] = not lost_pat.is_empty() or not lost_sig.is_empty()
	return out


# ---------------------------------------------------------------------------
# T3-L L5（2026-11-30）：换装预览的真实得失（元素倍率 / 符号 / 精度 / 状态概率 / 组合签名）
# 只读：读当前敌人元素、武器资源、PatternSystem；不写状态、不消耗 RNG、不自动装备。
# ---------------------------------------------------------------------------

# 「当前敌人」元素：只返回真实已知的元素。
# 战斗中 / 战后战利品（精英候选）→ 当前房间元素；间歇/商店 → 下一房未知，返回 ""（不编）。
# 敌人无属性时返回 "none"（倍率 ×1.0 是真实值，不是猜测）。
func swap_preview_enemy_element() -> String:
	if current_room == null:
		return ""
	var k := String(current_room.kind)
	if not (k in ["normal", "elite", "boss"]):
		return ""
	var in_battle: bool = game_state == FlowState.PLAYING
	var post: bool = room_flow != null and room_flow.post_battle_active
	if not in_battle and not post:
		return ""
	return String(current_room.element) if String(current_room.element) != "" else "none"


# 单把新武器的事实（相对一个被替换/加装的槽位）：元素倍率、伤害符号倍率、状态概率、精度、构筑差集。
# old_path == "" 表示「加装」（未满槽，不替换任何武器）。
func swap_preview_facts(old_path: String, new_path: String) -> Dictionary:
	var wd: WeaponData = load(new_path)
	if wd == null:
		return {}
	var enemy_elem: String = swap_preview_enemy_element()
	var known: bool = enemy_elem != ""
	var welem := String(wd.element)
	var slot: int = slot_of(old_path) if old_path != "" else -1
	var diffs: Dictionary = {}
	if old_path == "":
		var l2: Array = selected_loadout.duplicate()
		if not l2.has(new_path):
			l2.append(new_path)
		diffs = _pattern_diff_between(selected_loadout, l2)
	else:
		var l2: Array = selected_loadout.duplicate()
		var idx: int = l2.find(old_path)
		if idx >= 0:
			l2[idx] = new_path
		elif not l2.has(new_path):
			l2.append(new_path)
		diffs = _pattern_diff_between(selected_loadout, l2)
	# 伤害符号：元素由单一真源 ReelSystem.effective_element 决定，倍率走 ElementCounter.multiplier。
	var sym_rows: Array = []
	for sw in wd.symbols:
		if sw == null or sw.symbol == null:
			continue
		var sym: SymbolData = sw.symbol
		if String(sym.kind) != "damage":
			continue
		var e: String = ReelSystem.effective_element(sym, welem, wd.reel_element)
		var nm: String = String(sym.label) if String(sym.label) != "" else String(sym.name)
		sym_rows.append({
			"name": nm, "element": e,
			"mult": ElementCounter.multiplier(e, enemy_elem) if known else 0.0,
		})
	# 状态概率：只有 status_migrated 的武器有真实概率；未迁移武器不估算概率，只列状态符号。
	var status_text := ""
	if bool(wd.status_migrated) and float(wd.status_chance) > 0.0:
		var fam := String(wd.status_family)
		var fam_label: String = String(ComboCatalog.STATUS_LABELS.get(fam, fam))
		status_text = "%s %d%% ×%d层（每次攻击后判定）" % [
			fam_label, int(round(float(wd.status_chance) * 100.0)), int(wd.status_stacks)]
	else:
		var status_syms: Array[String] = []
		for sw in wd.symbols:
			if sw == null or sw.symbol == null:
				continue
			if String(sw.symbol.kind) == "status":
				status_syms.append(String(sw.symbol.label) if String(sw.symbol.label) != "" else String(sw.symbol.name))
		if not status_syms.is_empty():
			status_text = "状态符号：" + "、".join(status_syms) + "（入转轮，不按概率触发）"
	# 文案：只写真实数值；敌人未知时不写倍率行。
	var lines: Array[String] = []
	var mult: float = 0.0
	if known:
		mult = ElementCounter.multiplier(welem, enemy_elem)
		lines.append("对敌 %s：%s ×%s（%s）" % [
			ElementCounter.label(enemy_elem), ElementCounter.label(welem),
			ElementCounter.fmt_mult(mult), ElementCounter.relation(welem, enemy_elem)])
	if not sym_rows.is_empty():
		var sym_bits: Array[String] = []
		for r in sym_rows:
			if known:
				sym_bits.append("%s %s×%s" % [String(r["name"]), ElementCounter.label(String(r["element"])),
					ElementCounter.fmt_mult(float(r["mult"]))])
			else:
				sym_bits.append("%s %s" % [String(r["name"]), ElementCounter.label(String(r["element"]))])
		lines.append("符号：" + "、".join(sym_bits))
	if status_text != "":
		lines.append("状态：" + status_text)
	var hit_pct: int = int(round(weapon_hit_in_slot(new_path, slot) * 100.0))
	lines.append("精度：%d%%" % hit_pct)
	return {
		"enemy_element": enemy_elem,
		"enemy_label": ElementCounter.label(enemy_elem) if known else "",
		"weapon_element": welem,
		"weapon_element_label": ElementCounter.label(welem),
		"mult": mult,
		"mult_text": ElementCounter.fmt_mult(mult) if known else "",
		"relation": ElementCounter.relation(welem, enemy_elem) if known else "",
		"symbols": sym_rows,
		"status_text": status_text,
		"hit_pct": hit_pct,
		"pattern_text": String(diffs.get("text", "")),
		"gained_pat": diffs.get("gained_pat", []),
		"lost_pat": diffs.get("lost_pat", []),
		"gained_sig": diffs.get("gained_sig", []),
		"lost_sig": diffs.get("lost_sig", []),
		"loses_patterns": bool(diffs.get("loses_patterns", false)),
		"detail": "\n".join(lines),
	}


# 精英克制候选卡的完整事实（每把一个当前武器一个「替换后果」；未满槽另给「加装」）。
# 只读；不写状态、不消耗 RNG、不给出推荐/最优。
func counter_offer_facts(path: String) -> Dictionary:
	var wd: WeaponData = load(path)
	if wd == null:
		return {}
	var enemy_elem: String = swap_preview_enemy_element()
	var known: bool = enemy_elem != ""
	var welem := String(wd.element)
	var mult: float = ElementCounter.multiplier(welem, enemy_elem) if known else 0.0
	var facts := {
		"enemy_element": enemy_elem,
		"enemy_label": ElementCounter.label(enemy_elem) if known else "",
		"weapon_element": welem,
		"weapon_element_label": ElementCounter.label(welem),
		"mult": mult,
		"mult_text": ElementCounter.fmt_mult(mult) if known else "",
		"relation": ElementCounter.relation(welem, enemy_elem) if known else "",
		"short": "",
		"swaps": [],
		"install": {},
		"detail": "",
	}
	if known:
		facts["short"] = "对敌%s ×%s" % [String(facts["enemy_label"]), String(facts["mult_text"])]
	for old in selected_loadout:
		var f: Dictionary = swap_preview_facts(String(old), path)
		if f.is_empty():
			continue
		facts["swaps"].append({
			"old_path": String(old),
			"old_name": _shop_name(String(old), "weapon"),
			"facts": f,
			"detail": String(f.get("detail", "")),
			"pattern_text": String(f.get("pattern_text", "")),
			"unreachable": bool(f.get("loses_patterns", false)),
		})
	if selected_loadout.size() < int(_loadout_system.cat_cap("weapon")):
		facts["install"] = swap_preview_facts("", path)
	facts["detail"] = _counter_facts_detail(facts)
	return facts


# 候选卡 tooltip 文本：每个替换目标写清「换下谁、换得/失去什么、是否不可达」；加装同理。
func _counter_facts_detail(facts: Dictionary) -> String:
	var lines: Array[String] = []
	var base := String((facts.get("install", {}) as Dictionary).get("detail", ""))
	if base == "" and not (facts.get("swaps", []) as Array).is_empty():
		base = String((facts["swaps"][0] as Dictionary).get("detail", ""))
	if base != "":
		lines.append(base)
	for s in (facts.get("swaps", []) as Array):
		var d: Dictionary = s
		var head := "替换「%s」" % String(d.get("old_name", ""))
		var pt := String(d.get("pattern_text", ""))
		if pt != "":
			head += "：" + pt
		if bool(d.get("unreachable", false)):
			head += "（现有组合不可达）"
		lines.append(head)
	var inst: Dictionary = facts.get("install", {})
	if not inst.is_empty():
		var pt2 := String(inst.get("pattern_text", ""))
		if pt2 != "":
			lines.append("加装：" + pt2)
	return "\n".join(lines)



func _loadout_elements(loadout: Array) -> Array[String]:
	var out: Array[String] = []
	for wp in loadout:
		var wd: WeaponData = load(String(wp))
		if wd != null and String(wd.element) != "" and not out.has(String(wd.element)):
			out.append(String(wd.element))
	return out


func _elem_labels(elems: Array) -> Array[String]:
	var out: Array[String] = []
	for e in elems:
		out.append(ElementCounter.label(String(e)))
	return out


func _weapon_off_info(p: String, slot: int = -1) -> String:
	var res: WeaponData = load(p)
	var s_now: int = slot if slot >= 0 else slot_of(p)
	var tag := ""
	if s_now >= 0:
		tag = "武器槽 %d ｜ " % (s_now + 1)
	if res == null:
		return tag + "卸下：%s（熟练/调律保留）" % _shop_name(p, "weapon")
	var atk: int = weapon_power_in_slot(p, s_now)
	var out := tag + "卸下：%s · 攻%d · %s" % [res.weapon_name, atk, ElementCounter.label(res.element)]
	if mastery != null:
		for extra in [mastery.progress_text(p), mastery.imprint_text(p)]:
			if String(extra) != "":
				out += " · " + String(extra)
	out += "（熟练/调律保留；卸下后暂停贡献）"
	return out


# ItemTooltip 的运行时状态回调（只读；不改共享资源）。
func _tooltip_current_act() -> int:
	return int(current_act)


func _weapon_tooltip_state(path: String) -> Dictionary:
	if mastery == null or path == "":
		return {}
	return {
		"forge": mastery.forge_bonus(path),
		"progress": mastery.progress_text(path),
		"imprint": mastery.imprint_text(path),
		"power": weapon_power(path),
		"hit": weapon_hit(path),
		"style": _forge_styles.describe(path) if _forge_styles != null else "",
	}


func _on_reward_skip_pressed() -> void:
	# 战后阶段：免费跳过战利品并放弃本次成长；其余路径沿用旧跳过。
	if room_flow.post_battle_active:
		room_flow.skip_post_battle()
		return
	room_flow.finish_room(Callable(), reward_is_boss)


# ---------------------------------------------------------------------------
# Step 7：同层三选一交互（查看 / 确认 / 替换 / 重抽 / 跳过）
# ---------------------------------------------------------------------------

# 点击战利品卡：正常授予 / 重复转化直接结算；武器槽满先走替换弹层（取消则留在本屏）。
func _on_loot_offer_chosen(index: int) -> void:
	if hud != null and hud.reward_screen != null and bool(hud.reward_screen.get("_reel_rolling")):
		hud.reward_screen._finish_reel_roll_immediately()
		return
	var opt: Dictionary = _reward_system.loot_offer_option(index)
	if opt.is_empty():
		return
	if String(opt.get("kind", "")) == "queued_growth":
		var growth_res: Dictionary = _reward_system.settle_loot_queued_growth(opt.get("growth_entry", {}))
		if not bool(growth_res.get("ok", false)):
			hud._log("成长结算失败：%s" % String(growth_res.get("reason", "")))
			return
		room_flow.after_loot_settled()
		return
	var o_kind := String(opt.get("kind", ""))
	var o_path := String(opt.get("path", ""))
	if (o_kind == "consumable" or (o_kind == "item" and String(opt.get("category", "")) == "active")) \
			and o_path != "" and consumable_slots.size() >= CONSUMABLE_CAP:
		hud.request_consumable_replace("战利品：替换消耗品", _consumable_item_info(o_path),
			_consumable_replace_cands(),
			func(old_uid: String) -> void: _on_loot_consumable_replace_chosen(index, old_uid))
		return
	if bool(opt.get("needs_replace", false)):
		# D2：回路满 2 槽先选卸下哪一张，再走回路替换结算；取消不做任何改动。
		if String(opt.get("replace_kind", "")) == "circuit":
			var cid := String(opt.get("circuit_id", ""))
			if cid == "":
				return
			hud.request_circuit_replace("战利品：替换回路",
				"新回路：%s" % String(opt.get("title", "")),
				opt.get("replace_target", []),
				func(old_id: String) -> void: _on_loot_circuit_replace_chosen(index, old_id))
			return
		var p := String(opt.get("path", ""))
		if p == "" or selected_loadout.has(p):
			return
		hud.request_weapon_replace("战利品：替换武器", _weapon_info(p),
			func(old_path: String) -> void: _on_loot_replace_chosen(index, old_path), p)
		return
	if _telemetry != null:
		_telemetry.on_reward_pick("loot_" + String(opt.get("kind", "")))
	var res: Dictionary = _reward_system.settle_loot_offer(index)
	if not bool(res.get("ok", false)):
		hud._log("战利品结算失败：%s" % String(res.get("reason", "")))
		return
	room_flow.after_loot_settled()


func _on_loot_consumable_replace_chosen(index: int, old_uid: String) -> void:
	var res: Dictionary = _reward_system.settle_loot_consumable_replace(index, old_uid)
	if not bool(res.get("ok", false)):
		hud._log("战利品消耗品替换失败：%s" % String(res.get("reason", "")))
		return
	room_flow.after_loot_settled()


# 替换弹层选定旧武器：由 RewardSystem 统一结算并置位「已结算」（同一组只发一次）。
func _on_loot_replace_chosen(index: int, old_path: String) -> void:
	var res: Dictionary = _reward_system.settle_loot_replace(index, old_path)
	if not bool(res.get("ok", false)):
		hud._log("战利品替换失败：%s" % String(res.get("reason", "")))
		return
	room_flow.after_loot_settled()


# D2：替换弹层选定旧回路 → 统一结算；失败（含非法目标）不消耗本次结算机会。
func _on_loot_circuit_replace_chosen(index: int, old_id: String) -> void:
	var res: Dictionary = _reward_system.settle_loot_circuit_replace(index, old_id)
	if not bool(res.get("ok", false)):
		hud._log("战利品回路替换失败：%s" % String(res.get("reason", "")))
		return
	room_flow.after_loot_settled()


func _on_loot_offer_reroll() -> void:
	room_flow.on_loot_reroll()


func _on_loot_offer_lock_toggled(index: int) -> void:
	room_flow.on_loot_lock_toggled(index)


func _on_loot_offer_skip() -> void:
	# UI「跳过 · 免费」= 只跳过战利品，不发奖励；成长位照常提供。
	room_flow.skip_loot()


func _on_post_battle_defer() -> void:
	room_flow.defer_growth()


# M1：战后成长屏的成长位（技艺 / 铭印 / 下一房对策）。与奖励卡走同一条收尾路径：
# 应用 → finish_room（三槽屏激活时自动路由到 finish_post_battle）。
func _on_post_battle_growth_chosen(cand: Dictionary) -> void:
	if _telemetry != null:
		_telemetry.on_reward_pick("growth_" + String(cand.get("kind", "")))
	var ok: bool = _post_battle.apply_choice(cand)
	if not ok:
		_post_battle.drop(cand)   # 失效候选不阻塞界面；对应待选仍留在下一房成长位
		hud._log("成长候选已失效，本次未结算")
	else:
		hud._log("📈 %s" % room_flow._growth_summary_text())
	room_flow.finish_room(Callable(), false)


func _on_boss_reward_chosen(cand: Dictionary) -> void:
	if hud != null and hud.reward_screen != null and bool(hud.reward_screen.get("_reel_rolling")):
		hud.reward_screen._finish_reel_roll_immediately()
		return
	if _telemetry != null:
		_telemetry.on_reward_pick("boss_" + String(cand.get("kind", "")))
	# 武器槽上限 2：BOSS 武器战利品满 2 时 → 替换弹层（旧武器回 owned 图鉴）
	if cand.get("kind", "") == "boss_weapon" and selected_loadout.size() >= _loadout_system.cat_cap("weapon"):
		var p: String = cand.get("path", "")
		if p != "" and not selected_loadout.has(p):
			hud.request_weapon_replace("★ BOSS 战利品：替换武器", _weapon_info(p), func(old_path: String):
				_apply_boss_weapon_replace(p, old_path), p)
			return
	_finish_room(func(): _reward_system.apply_boss_reward(cand), true)


func _apply_boss_weapon_replace(p: String, old_path: String) -> void:
	if p == "" or not selected_loadout.has(old_path) or selected_loadout.has(p):
		_finish_room(Callable(), true)
		return
	var old_name = _shop_name(old_path, "weapon")
	var slot: int = selected_loadout.find(old_path)
	if slot < 0 or not replace_weapon_at_slot(slot, p):
		room_flow.finish_room(Callable(), reward_is_boss)
		return
	_reward_system.remember_weapon(p)
	if _telemetry != null:
		_telemetry.on_weapon_swap()
	if _journal != null:
		_journal.note_weapon_change(String(old_name), _shop_name(p, "weapon"), "BOSS 战利品")
	_build_pool(selected_loadout)
	hud._log("BOSS 武器替换：%s → %s" % [old_name, _shop_name(p, "weapon")])
	_finish_room(Callable(), true)


func _finish_room(apply_fn: Callable, is_boss: bool) -> void:
	room_flow.finish_room(apply_fn, is_boss)


func _on_meta_choice_chosen(opt: Dictionary) -> void:
	room_flow.on_meta_choice_chosen(opt)


# S5-2：生涯定向解锁（唯一入口 meta_screen）→ 写入拥有池/图鉴 → 刷新界面。
# 连续点击防护由 meta_screen.begin_claim() 把守；claim 走 CareerSystem 唯一 API。
func _on_career_unlock_chosen(path: String) -> void:
	var ms = hud.meta_screen
	if ms != null and not ms.begin_claim():
		return
	var r: Dictionary = _career.claim_directed(path) if _career != null else {"ok": false, "reason": "no_career"}
	if not bool(r.get("ok", false)):
		if ms != null: ms.on_claim_resolved(false)
		hud._log("生涯解锁：选择失败（%s）" % String(r.get("reason", "候选已失效")))
		return
	var res = load(path)
	var nm := path.get_file().get_basename()
	if res is WeaponData:
		nm = String(res.weapon_name)
	elif res is SkillData:
		nm = String(res.get("buff_name")) if res.get("buff_name") != null else nm
	elif res is ItemData:
		nm = String(res.item_name)
	hud._log("生涯解锁：获得 %s（已写入图鉴与开局拥有池）" % nm)
	hud._refresh_meta()
	if ms != null:
		ms.on_claim_resolved(true)   # 统一刷新；不再另行 _show_meta_choice
	else:
		hud._show_meta_choice()


func _confirm_loadout() -> void:
	_loadout_system.confirm_loadout()


func _apply_charms() -> void:
	_loadout_system.apply_charms()


# M5 元进度（铁砧锻造 + 存档持久化）已全迁至 MetaStore（load/save/seed/sanitize/award_gold）
# ---------------------------------------------------------------------------
# S6–S12 商店逻辑已抽至 ShopSystem（步骤3）：shop_price / shop_name / roll_shop /
# on_shop_buy_pressed / sell_price / on_shop_sell_pressed
func _shop_price(kind: String, owned: int = -1, item_path: String = "") -> int:
	return _shop_system.shop_price(kind, owned, item_path)


func _shop_name(path: String, kind: String) -> String:
	return _shop_system.shop_name(path, kind)


func _roll_shop() -> void:
	_shop_system.roll_shop()


# 商店状态变更后的统一 UI 刷新（买卖/金币升级共用，防新增路径漏刷）
func _after_shop_change() -> void:
	hud._refresh_shop()
	hud._refresh_meta()
	if _chapter_intro != null and _chapter_intro.visible:
		_chapter_intro.refresh_sanctuary_status()


func _on_shop_buy_replace_pressed(offer: Dictionary, old_path: String) -> void:
	_shop_system.on_shop_buy_replace_pressed(offer, old_path)
	_after_shop_change()


func _on_shop_buy_pressed(offer: Dictionary) -> void:
	_shop_system.on_shop_buy_pressed(offer)
	_after_shop_change()


func _sell_price(kind: String, path: String) -> int:
	return _shop_system.sell_price(kind, path)


func _on_shop_sell_pressed(path: String, kind: String) -> void:
	_shop_system.on_shop_sell_pressed(path, kind)
	_after_shop_change()


# 商店货架刷新（2026-08-09）：Balatro 式递增价 + 每房间歇期限次，见 shop_system.on_shop_reroll_pressed
func _on_shop_reroll_pressed() -> void:
	_shop_system.on_shop_reroll_pressed()
	_after_shop_change()


func _on_shop_leave_pressed() -> void:
	room_flow.on_shop_leave_pressed()


# 间歇态 / 下一房 / 铁砧入口：已迁 RoomFlow（P2 架构还债，2026-08-24）——单行转发。
func _enter_interroom(roll_shop: bool = true) -> void:
	room_flow.enter_interroom(roll_shop)


func _on_next_room_pressed() -> void:
	room_flow.on_next_room_pressed()


# 体验单（2026-12-09）：ESC 菜单组合图鉴的只读取数入口。
# 复用 ComboCatalog.build_rows()；last_acc 传空——图鉴是整本目录，不显示「本轮会触发什么」。
func combo_codex_rows() -> Array[Dictionary]:
	return ComboCatalog.build_rows(
		_pattern_system, selected_loadout, Callable(self, "_pattern_tag_of"), {})


# 体验单（2026-12-09）：ESC 菜单「本局概览」的只读快照。
# 全部取自现有字段；锻魂/研磨按 growth.boon_total() 从 run_power_bonus 拆分，不新增统计字段。
func run_overview() -> Dictionary:
	var room_name := ""
	var room_kind := ""
	if room_index >= 0 and room_index < ROOMS.size():
		var r: RoomData = ROOMS[room_index]
		room_name = String(r.name)
		room_kind = String(r.kind)
	var power_total := int(_reward_system.run_power_bonus)
	var boon_total := int(growth.boon_total()) if growth != null else 0
	var boon_choices: Dictionary = (growth.boon_choices as Dictionary).duplicate() if growth != null else {}
	var boon_hp_total := int(growth.boon_hp_total()) if growth != null else 0
	var heal_charges := 0
	if not heal_consumable_used_this_room:
		for slot in consumable_slots:
			var path := String(slot.get("path", ""))
			if path == "" or not ResourceLoader.exists(path):
				continue
			var data = load(path)
			if data != null and String(data.get("effect")) == "heal":
				heal_charges += int(slot.get("charges", 0))
	var consumables: Array[String] = []
	for slot in consumable_slots:
		consumables.append("%s×%d" % [
			_display_name(String(slot.get("path", ""))), int(slot.get("charges", 0))])
	var act_boss_name := ""
	var act_boss_elem := ""
	var act_boss_weak := "无"
	if current_room != null and bool(current_room.final_boss):
		act_boss_name = "终局"
		act_boss_elem = "终局"
	else:
		var binfo: Dictionary = chapter_intro_data(maxi(1, int(current_act)))
		act_boss_name = String(binfo.get("boss_name", ""))
		act_boss_elem = String(binfo.get("boss_element_label", ""))
		var wk: Array = binfo.get("weakness", [])
		if wk.size() > 0:
			act_boss_weak = ", ".join(PackedStringArray(wk))
	return {
		"act_boss_name": act_boss_name,
		"act_boss_elem": act_boss_elem,
		"act_boss_weak": act_boss_weak,
		"boon_reroll_discount": int(growth.boon_reroll_discount()) if growth != null else 0,
		"boon_shop_free_rerolls": int(growth.boon_shop_free_rerolls()) if growth != null else 0,
		"act": int(current_act),
		"room_no": int(room_index) + 1,
		"room_total": _run_room_total(),
		"room_name": room_name,
		"room_kind": room_kind,
		"gold": int(gold),
		"weapons": _display_names(selected_loadout),
		"skills": _display_names(selected_skills),
		"charms": _display_names(selected_charms),
		"consumables": consumables,
		"boon_total": boon_total,
		"boon_choices": boon_choices,
		"boon_hp_total": boon_hp_total,
		"grind_total": maxi(0, power_total - boon_total),
		"power_total": power_total,
		"free_spins": int(free_spin_budget),
		"heals": heal_charges,
		"heal_used": bool(heal_consumable_used_this_room),
	}


func _display_names(paths: Array) -> Array[String]:
	var out: Array[String] = []
	for p in paths:
		out.append(_display_name(String(p)))
	return out


# 构筑展示名：武器用 name，技能用 buff_name，护符/消耗品用 item_name；取不到回退文件名。
func _display_name(path: String) -> String:
	var fallback := path.get_file().get_basename()
	if path == "" or not ResourceLoader.exists(path):
		return fallback
	var res = load(path)
	if res == null:
		return fallback
	for key in ["name", "item_name", "buff_name"]:
		var v = res.get(key)
		if v != null and String(v) != "":
			return String(v)
	return fallback


# 体验单（2026-12-09）：章节头数据 = ChapterInfo + 本幕锻魂只读预览。
# 预览由 growth 统一给出（power/total/granted），章节头只负责显示；ACT1 返回空 boon。
func chapter_intro_data(act: int) -> Dictionary:
	var data: Dictionary
	if run_nodes != null:
		data = _node_chapter_data(act)   # B1/B3：节点模式顺序由玩家选择，只公开本幕 Boss
	else:
		data = ChapterInfo.for_run(ROOMS, act)
	if data.is_empty() or growth == null:
		return data
	data["boon"] = growth.act_boon_preview(act)
	return data


# M-02b：ACT1 开幕信息公开。房间已经开起来（_start_room(0) 不自动 spin），
# 因此这里不设 pending、不阻断流程；确认只关屏。
# Sprint 7A：ACT1 开局零阻塞——不再弹出全屏 ChapterIntro，只记录已展示与非阻塞日志，
# chapter_intro_data(1) 数据真源保留，Boss 情报由 ESC 本局概览常驻可查。
func show_chapter_intro_at_run_start() -> bool:
	if _chapter_shown_acts.has(1):
		return false
	_chapter_shown_acts[1] = true
	var data: Dictionary = chapter_intro_data(1)
	if hud != null and not data.is_empty():
		var wk: Array = data.get("weakness", [])
		var wk_txt: String = ", ".join(PackedStringArray(wk)) if wk.size() > 0 else "无"
		hud._log("◆ %s · 幕名开启，本幕首领：%s（%s · 弱 %s）" % [
			String(data.get("chapter_name", "ACT I")), String(data.get("boss_name", "")),
			String(data.get("boss_element_label", "")), wk_txt])
	invalidate_state()
	return false


# Sprint 7A：进入幕间圣所时冻结生成下一幕行商货架（独立局部 RNG，读档不在这里重掷）。
func _prepare_sanctuary(act: int) -> void:
	if _shop_system == null:
		return
	if _chapter_intro != null:
		_chapter_intro.controller = self
	_shop_system.roll_sanctuary_shop(act)
	_shop_system.reroll_used = 0
	invalidate_state()


# M-02b：线性模式跨幕时，在首个战斗房前显示章节头。
# 返回 true = 已显示并拦截本次进房（锻魂/进房延到章节头确认回调）；
# 返回 false = 无需显示，调用方照常推进。
# 仅当 next 房 act > current_act（真正的跨幕首房）且该幕未显示过时触发；真·最终 Boss 房不触发。
func maybe_show_chapter_intro(next_idx: int) -> bool:
	# 已有一屏挂着：拦住本次进房，等确认回调推进（否则会绕过章节头直接开房）
	if _chapter_pending_next_idx >= 0:
		return true
	if _chapter_intro == null or next_idx <= 0 or next_idx >= ROOMS.size():
		return false
	var next_room: RoomData = ROOMS[next_idx]
	var next_act: int = int(next_room.act)
	if next_act <= int(current_act):
		return false
	if bool(next_room.final_boss):   # 真·最终不插普通幕章节头
		return false
	if _chapter_shown_acts.has(next_act):
		return false
	var data: Dictionary = chapter_intro_data(next_act)
	if data.is_empty():
		return false
	_chapter_pending_next_idx = next_idx
	if not _chapter_intro.show_for_run(data):
		_chapter_pending_next_idx = -1
		return false
	_chapter_shown_acts[next_act] = true
	in_interroom = true   # 跨幕圣所属幕间间歇枢纽（也是选完锻魂后可安全存档的前提）
	_prepare_sanctuary(next_act)
	_refresh_interroom_entry()
	invalidate_state()
	return true


# 章节头确认/关闭回调：只推进房间，不再自动发锻魂。
# 体验单（2026-12-10）：锻魂必须由玩家在章节头里选择，选择时经 boon_chosen 立即发放。
# 未选择就走到这里（仅测试直调可能）→ 不推进、保留 pending，等选完再关闭。
func _on_chapter_intro_continued(act: int) -> void:
	var idx: int = _chapter_pending_next_idx
	if idx < 0:
		return
	var next_act: int = int(current_act)
	if run_nodes != null:
		next_act = int(run_nodes.act)   # B3：节点模式章节头永远属于「即将进入的那一幕」
	elif idx < ROOMS.size():
		next_act = int((ROOMS[idx] as RoomData).act)
	# growth.enabled=false 的探针/对照组不跑锻魂，也不允许因此卡住换幕。
	if next_act >= 2 and growth != null and growth.enabled and not growth.granted_acts.has(next_act):
		return   # B2：未选择不可进房
	if hud != null:
		hud.hide_shop_screen()
	_chapter_pending_next_idx = -1
	_maybe_show_act_boon_banner(act)   # 关屏横幅：同幕只一次，非模态
	if run_nodes != null:
		_node_present_current()   # B3：章节头确认后才显示本幕第一个岔路
	else:
		in_interroom = false             # 圣所关闭进入战斗房（与 on_next_room_pressed 同口径）
		_start_room(idx)                   # 再进入本幕第一房


# 体验单（2026-12-10）：章节头里的锻魂选择。发放与记录同一次调用内完成，
# 章节头随后切「已选择」只读态；关屏横幅延到章节头关闭后。
func _on_chapter_intro_boon_chosen(act: int, kind: String) -> void:
	if growth == null:
		return
	growth.grant_act_boon(act, kind)
	if _reward_system != null and _reward_system._draft_composer != null:
		_reward_system._draft_composer.paid_reroll_base_discount = int(growth.boon_reroll_discount())
	if _chapter_intro != null:
		_chapter_intro.refresh_sanctuary_status()


# 体验单（2026-12-10）：关闭章节头后的非模态横幅（HUD 顶部滑入、2 秒淡出）。
# 不拦输入、不暂停、不消耗 RNG；同幕只出现一次。
func _maybe_show_act_boon_banner(act: int) -> void:
	if act < 2 or growth == null or _boon_banner_acts.has(act):
		return
	if not growth.boon_choices.has(act):
		return
	_boon_banner_acts[act] = true
	if hud != null:
		hud.show_act_boon_banner(growth.act_boon_banner_text(act))


# T3-L L6（2026-11-30）：本幕首领公开信息（只读 ChapterInfo）。
# 名称/元素/弱点/抗性/核心机制均来自 RoomData 与元素克制表；不含推荐、最优或准备方向。
func act_boss_info(act: int = -1) -> Dictionary:
	var a: int = maxi(1, int(current_act)) if act < 0 else act
	return ChapterInfo.for_run(ROOMS, a)


# T0-5：线性模式幕间锻魂——进入下一房前检测即将进入的真实 ACT 变化。
# 体验单（2026-12-10）：正式流程改为玩家在章节头二选一（_on_chapter_intro_boon_chosen）；
# 本函数保留给不驱动 UI 的探针/旧自动流程，按默认「淬锋」发放，幂等由 granted_acts 守卫。
func _maybe_grant_linear_act_boon(next_idx: int) -> void:
	if next_idx <= 0 or next_idx >= ROOMS.size():
		return
	var next_act: int = int((ROOMS[next_idx] as RoomData).act)
	if next_act <= int(current_act):
		return
	growth.grant_act_boon(next_act)


func _on_anvil_back_pressed() -> void:
	room_flow.on_back_to_loadout()


func _full_reset() -> void:
	_loadout_system.full_reset()


# 新一局公共状态重置（不含开战）：已迁至 LoadoutSystem.reset_run_state（P2 架构还债，2026-08-24）——单行转发。
func _reset_run_state() -> void:
	if turn_flow != null:
		turn_flow.cancel_active_turn()
	_loadout_system.reset_run_state()
	if combat != null:
		combat.presentation_begin_run()   # T3-M0：新局清零只读表现计时（不改行为）
	last_settlement_acc = {}   # T3-3 C 轮：新局清空上一 SPIN 的只读结算快照
	damage_ledger.begin(0, 0)   # T4：新局清空伤害事件账本
	_linear_camp_op_granted = false   # T0-1：跨局防御，避免上局中途退出的营地挂起标记污染新局
	# M-02b：新局清空章节头显示记录与待办，防止跨局污染
	_chapter_shown_acts.clear()
	_chapter_pending_next_idx = -1
	_boon_banner_acts.clear()
	battles_fought = 0   # 体验单（2026-12-10）：本局已结算战斗数随新局清零
	if _unlock_system != null:
		_unlock_system.reset_run_state()
	_linear_events_used = []   # 段 3：线性事件记账随新局清零
	_run_save_loading = false
	run_nodes = null     # 体验单（2026-12-10）：节点状态机随新局重建（run_node_mode 关闭时恒为 null）
	if _chapter_intro != null:
		_chapter_intro.reset_shown()
		_chapter_intro.hide()
	# 每局固定一次，不消耗 RNG；供特殊房 RNG 播种（固定目录价后不再用于定价）。
	# forced_run_seed >= 0 时优先取它（测试/探针可复现入口）；-1 仍取墙钟，生产默认行为不变。
	shop_run_seed = maxi(1, forced_run_seed) if forced_run_seed >= 0 else maxi(1, Time.get_ticks_msec())
	# Draft 随机流由 run_seed 统一派生（规则只写在 DraftComposer.derive_run_seed 一处）。
	if _reward_system != null and _reward_system._draft_composer != null:
		_reward_system._draft_composer.reseed_from_run(shop_run_seed)
	if weapon_slots != null:
		weapon_slots.reset_run()   # 只清本局槽位成长，不动图鉴 / 历史最高熟练
	if _weapon_awakening != null:
		_weapon_awakening.reset_run()
	if room_flow != null:
		room_flow.reset_flow()   # Step 7：清掉上一局未完成的战后结算状态
	if _career != null:
		_career.reset_run()   # G6-01：每局临时成就标记清零（跨局解锁仍在 meta）
	if _run_summary != null:
		_run_summary.snapshot()   # G6-03：记录本局拥有池基线（局末算新收藏）
	if _telemetry != null:
		_telemetry.reset()   # M1-06：新一局遥测清零
	if _journal != null:
		_journal.reset()   # G5 工具：新一局记录清空（start_run 在 full_reset 末尾启动）
	if readability != null:
		readability.reset_run()   # P1：目标声明与停轮统计随新局重置
	free_spin_budget = 2   # T3-J3：本局共享免费重转预算
	heal_consumable_used_this_room = false   # T3-J4：每房治疗标记随新局复位
	element_affinity.clear()   # P3：本局元素构筑奖励计数清零
	pattern_param_overrides.clear()  # P1-B：本局牌谱参数覆盖清零
	reel_controls.clear()
	triple_tempo_pending = false   # P1-C：本局滚轴操控清零
	symbol_effect_overrides.clear()  # P1.1②：本局符号效果覆盖清零
	if circuit_system != null:
		circuit_system.reset_run()   # G4：本局回路仓库/槽/日志清零
	if charm_effects != null:
		charm_effects.reset_run()   # Sprint 1A：新局清零护符/遗物钩子状态
	if hud != null:
		hud._refresh_p1_ui()


# 房间是否为 BOSS 房：以 RoomData.kind == "boss" 判定（不再依赖「最后一间」的位置约定，
# 否则插入熔毁之间等中间房型会让 BOSS 判定错位）。
func _is_boss_room(idx: int) -> bool:
	return idx >= 0 and idx < ROOMS.size() and ROOMS[idx].kind == "boss"


# 是否为本局最后一间房（=通关整局）。S10 起一局有 3 个幕 BOSS，只有最后一个才结束 run：
# 幕一/幕二 BOSS 通关后照常进商店并推进下一房，否则幕二幕三永远进不去。
# 体验单（2026-12-11）B 组：节点模式 ROOMS 按节点逐步追加，只有真·最终 Boss 才是整局末尾。
func _is_run_final(idx: int) -> bool:
	if run_nodes != null:
		if idx < 0 or idx >= ROOMS.size():
			return false
		var r: RoomData = ROOMS[idx]
		if r == null:
			return false
		if bool(r.final_boss):
			return true
		# 隐藏终局未解锁：ACT3 常规首领即为节点模式本局终点
		return String(r.kind) == "boss" and int(r.act) >= int(BALANCE.run_acts) and not should_enter_final_boss()
	return idx >= ROOMS.size() - 1


# 是否还有下一场战斗（M1 成长位「下一房对策」判定）。
func has_next_battle() -> bool:
	if run_nodes != null:
		return not _is_run_final(room_index)
	if room_index >= 0 and room_index < ROOMS.size() and not ROOMS[room_index].final_boss \
			and String(ROOMS[room_index].kind) == "boss" and int(ROOMS[room_index].act) >= int(BALANCE.run_acts) \
			and room_index + 1 >= ROOMS.size() and should_enter_final_boss():
		return true   # 线性模式本局刚凑齐 12/12，结算时将动态追加终局首领
	return room_index + 1 < ROOMS.size()


# T25 对局构建 / BOSS 加权抽取 / 房间语义排序：已迁至 RunSetup（P2 架构还债，2026-08-24）——单行转发。
func _build_run() -> Array[RoomData]:
	return run_setup.build_run()


func _pick_boss(candidates: Array) -> RoomData:
	return run_setup.pick_boss(candidates)


func _sort_rooms(rms: Array) -> Array:
	return run_setup.sort_rooms(rms)


func _start_room(idx: int) -> void:
	if idx >= ROOMS.size():                 # 兜底：越界视为通关整局，走元进度三选一而非崩溃
		_reward_system.show_meta_choice()
		return
	# 体验单（2026-12-10）：存档点 = 进入任意房间之前（固定/营地/Boss）。
	# 战斗房在「开局护盾已结算、首回合尚未开始」处写档（见 start_room_data），
	# 营地/宝箱/事件在各自入口写档；读档恢复走的同一条路径由 _run_save_loading 跳过。
	# 体验单（2026-12-11）①：ria 回到「按战斗序号」，与旧线性模式同口径——
	# 节点模式不再按节点号映射，统一传 -1 让 ante_scale 扫描 ROOMS（宝箱/事件/营地/商店不占序号）。
	if run_nodes != null:
		var rr: RoomData = ROOMS[idx]
		start_room_data(rr, idx, -1, bool(rr.final_boss))
		return
	start_room_data(ROOMS[idx], idx, -1, false)


# ---------------------------------------------------------------------------
# 体验单（2026-12-11）B 组：节点模式接管
# 开关 run_node_mode 打开后，ROOMS 不再开局一次铺满：每结算一个节点才追加一间房。
# 岔路必须先出候选（歇期三选一）→ 玩家选择 → 生成该房 → 进入；
# 营地（9）/ Boss（10）为固定节点，进入时直接生成。
# 章节头顺序：进入新一幕 → 章节头（含幕间锻魂）→ 确认 → 该幕第一个岔路。
# ---------------------------------------------------------------------------

# 体验单（2026-12-11）①：节点模式不再有「节点号 → ria」映射。
# ria 一律由 ante_scale 扫描 ROOMS 得出，与旧线性模式同一口径。


# 本局预计房间总数：节点模式 = 幕数 × 10 + 真·最终（若启用）；线性模式 = ROOMS.size()。
func _run_room_total() -> int:
	if run_nodes != null:
		return int(BALANCE.run_acts) * RUN_NODES.NODES_PER_ACT \
			+ (1 if bool(BALANCE.run_include_final_boss) else 0)
	return ROOMS.size()


# —— Sprint 6A：12 常规首领真源与隐藏终局门控（只读 meta、零全局 RNG）——
const FINAL_BOSS_PATH_FALLBACK := "res://resources/rooms/hero_shadow.tres"


func regular_boss_paths() -> Array[String]:
	var out: Array[String] = []
	for r in ALL_ROOMS:
		if r != null and String(r.kind) == "boss" and not bool(r.final_boss):
			out.append(String(r.resource_path))
	out.sort_custom(func(a: String, b: String) -> bool:
		var ra := load(a) as RoomData
		var rb := load(b) as RoomData
		var aa := int(ra.act) if ra != null else 0
		var bb := int(rb.act) if rb != null else 0
		if aa != bb:
			return aa < bb
		return a < b)
	return out


func defeated_regular_boss_set() -> Dictionary:
	var valid := {}
	for p in regular_boss_paths():
		valid[String(p)] = true
	var out := {}
	var career = meta.get("career", {}) if meta is Dictionary else {}
	if career is Dictionary and (career as Dictionary).get("bosses", []) is Array:
		for b in (career as Dictionary)["bosses"]:
			var sb := String(b)
			if valid.has(sb):
				out[sb] = true
	var unlocks = meta.get("unlocks", {}) if meta is Dictionary else {}
	if unlocks is Dictionary and (unlocks as Dictionary).get("stats", {}) is Dictionary:
		var st: Dictionary = (unlocks as Dictionary)["stats"]
		if st.get("boss_ids", []) is Array:
			for b2 in st["boss_ids"]:
				var sb2 := String(b2)
				if valid.has(sb2):
					out[sb2] = true
	return out


func is_final_boss_unlocked() -> bool:
	var paths := regular_boss_paths()
	if paths.size() != 12:
		return false
	var def := defeated_regular_boss_set()
	for p in paths:
		if not def.has(p):
			return false
	return true


func is_final_boss_defeated() -> bool:
	var fb_path := FINAL_BOSS_PATH_FALLBACK
	var fb := _find_final_boss()
	if fb != null and String(fb.resource_path) != "":
		fb_path = String(fb.resource_path)
	var career = meta.get("career", {}) if meta is Dictionary else {}
	if career is Dictionary and (career as Dictionary).get("bosses", []) is Array \
			and (career as Dictionary)["bosses"].has(fb_path):
		return true
	var unlocks = meta.get("unlocks", {}) if meta is Dictionary else {}
	if unlocks is Dictionary and (unlocks as Dictionary).get("stats", {}) is Dictionary:
		var st: Dictionary = (unlocks as Dictionary)["stats"]
		if st.get("boss_ids", []) is Array and (st["boss_ids"] as Array).has(fb_path):
			return true
		if int(st.get("final_peaceful", 0)) > 0 or int(st.get("final_kills", 0)) > 0 \
				or int(st.get("final_clears", 0)) > 0:
			return true
	return false


func should_enter_final_boss() -> bool:
	if BALANCE == null or not bool(BALANCE.run_include_final_boss):
		return false
	if demo_active() and demo_config.act_only:
		return false
	return is_final_boss_unlocked()


func _find_final_boss() -> RoomData:
	for r in ALL_ROOMS:
		if r != null and bool(r.final_boss):
			return r
	return null


# 节点模式章节头：本幕 Boss 提前抽定用于公开信息；房间顺序由玩家选择，不预告。
func _node_chapter_data(act: int) -> Dictionary:
	var boss: RoomData = run_nodes.act_boss() if run_nodes != null else null
	if boss == null:
		return {}
	var data: Dictionary = ChapterInfo.for_run([boss], act)
	if not data.is_empty():
		data["flow"] = []
	return data


# 新局入口：先建第一幕节点，再出章节头（确认后才显示第 1 个岔路候选）。
func _node_start_run() -> void:
	if run_nodes == null:
		return
	room_index = -1
	current_room = null
	current_act = int(run_nodes.act)
	# Sprint 7A：节点模式 ACT1 同样不弹章节头，直接展示节点 1 岔路/转轮待机
	show_chapter_intro_at_run_start()
	in_interroom = true
	_node_present_current()
	_refresh_interroom_entry()


func _node_show_chapter(act: int) -> bool:
	if act < 2 or _chapter_intro == null or _chapter_shown_acts.has(act):
		return false
	var data: Dictionary = chapter_intro_data(act)
	if data.is_empty():
		return false
	if not _chapter_intro.show_for_run(data):
		return false
	_chapter_shown_acts[act] = true
	_prepare_sanctuary(act)
	_chapter_pending_next_idx = maxi(0, int(room_index) + 1)   # 仅作“等确认”哨兵
	in_interroom = true
	_refresh_interroom_entry()
	invalidate_state()
	return true


# 展示/推进到当前节点（2026-12-13 战前单卡确认）：
# 展示/推进到当前节点（2026-12-27 十节点单带转轮）：
# - enemy_reel / special_reel：待机态（in_interroom = true），冻结条带后落盘，玩家按 SPIN 开转；
#   仅 1 个合法结果时出单张确认卡；特殊房 0 类合法自动跳过；敌人 0 合法记录资源错误不伪造房间。
# - 固定节点（精英/营地/Boss）：歇页单张确认卡，点击才进入。
func _node_present_current() -> void:
	if run_nodes == null:
		return
	if run_nodes.act_done():
		_node_begin_next_act()
		return
	var n: Dictionary = run_nodes.current_node()
	if n.is_empty():
		return
	var node_kind := String(n.get("kind", ""))
	in_interroom = true
	hud._hide_overlay()
	if run_nodes.is_reel_node():
		run_nodes.prepare_current()
		if run_nodes.route_reel == null or run_nodes.route_reel.cells.is_empty():
			if node_kind == "special_reel":
				run_nodes.advance()
				_node_present_current()
				return
			Debug.error("节点模式：节点 %d 敌人转轮无合法敌人，记录资源错误" % int(run_nodes.index))
	if not _run_save_loading:
		RUN_SAVE.save_run(self, int(room_index))
	_refresh_interroom_entry()
	invalidate_state()


func node_choose(i: int) -> bool:
	if run_nodes == null or not run_nodes.is_choice_node():
		return false
	if _node_entered(run_nodes.current_node()):
		return false
	if run_nodes.choose(i).is_empty():
		return false
	_node_enter_current()
	return true


func _on_node_choice_confirmed(index: int) -> void:
	node_choose(index)


# 路线转轮开转入口（UI SPIN / 空格共用）。
func node_reel_spin() -> bool:
	if run_nodes == null or not in_interroom or not run_nodes.is_reel_node():
		return false
	if _chapter_pending_next_idx >= 0 or run_nodes.route_reel == null:
		return false
	if readability != null:
		run_nodes.route_reel.preset = String(readability.preset)
	return bool(run_nodes.route_reel.spin())


# 路线转轮停轮入口：stop() 锁定当帧立即强制落盘（吸附前），写死 stopped_index 与 chosen。
func node_reel_stop() -> Dictionary:
	if run_nodes == null or not in_interroom or not run_nodes.is_reel_node():
		return {}
	if run_nodes.route_reel == null:
		return {}
	var c: Dictionary = run_nodes.route_reel.stop()
	if not c.is_empty():
		run_nodes.commit_reel_result()
		if not _run_save_loading:
			RUN_SAVE.save_run(self, int(room_index))
	return c


# 吸附完成后由 RouteReelView 回调：进入已锁定的房间。
func _on_route_reel_settled() -> void:
	if run_nodes == null or not in_interroom or not run_nodes.is_reel_node():
		return
	if run_nodes.route_reel == null or run_nodes.route_reel.stopped_index < 0:
		return
	run_nodes.commit_reel_result()
	_node_enter_current()


# 固定节点或单结果转轮的单张确认卡（点击才进入）。
func _on_node_fixed_confirmed() -> void:
	if run_nodes == null or not in_interroom or _run_save_loading:
		return
	if _node_entered(run_nodes.current_node()):
		return   # 已进入：防重复
	if run_nodes.is_reel_node():
		run_nodes.choose(0)
	_node_enter_current()


# 当前节点是否已生成/进入。新档读 `entered`；旧档无该字段时按「本幕已生成房数」推断。
func _node_entered(n: Dictionary) -> bool:
	if n.is_empty():
		return false
	if n.has("entered"):
		return bool(n["entered"])
	return int(run_nodes.index) <= _node_act_room_count()


# 当前幕已生成的房数（不含真·最终 Boss）：仅用于旧档兼容推断。
func _node_act_room_count() -> int:
	if run_nodes == null:
		return 0
	var a := int(run_nodes.act)
	var c := 0
	for r in ROOMS:
		if int(r.act) == a and not bool(r.final_boss):
			c += 1
	return c


func node_pending_candidates() -> Array:
	return run_nodes.candidates() if run_nodes != null else []


# 当前节点（岔路已选 / 营地 / Boss）生成房间、追加 ROOMS、进房前存档由 start_room_data 负责。
func _node_enter_current() -> void:
	if run_nodes == null:
		return
	if _node_entered(run_nodes.current_node()):
		return   # 本节点已生成/已进入：防重复（固定节点卡双击、读档重入）
	if run_nodes.is_reel_node():
		if run_nodes.route_reel == null or run_nodes.route_reel.stopped_index < 0:
			return
		run_nodes.commit_reel_result()
	var r: RoomData = run_nodes.materialize_node()
	if r == null:
		Debug.warn("节点模式：节点 %d 无法生成房间" % int(run_nodes.index))
		return
	run_nodes.current_node()["entered"] = true
	run_nodes.commit_entry()
	ROOMS.append(r)
	var idx: int = ROOMS.size() - 1
	in_interroom = false
	_refresh_interroom_entry()
	start_room_data(r, idx, -1, bool(r.final_boss))


# 歇期「下一房」/ 宝箱自动推进：结算当前节点并展示/进入下一个节点。
func _node_advance_and_present() -> void:
	if run_nodes == null:
		return
	if _chapter_pending_next_idx >= 0:
		return   # 章节头未确认：不许绕过
	var n: Dictionary = run_nodes.current_node()
	if not n.is_empty() and not _node_entered(n):
		in_interroom = true
		_refresh_interroom_entry()
		return
	if run_nodes.route_reel != null and run_nodes.is_reel_node() \
			and run_nodes.route_reel.stopped_index < 0:
		_node_present_current()
		return
	run_nodes.advance()
	_node_present_current()


# 本幕走完：进入下一幕（先章节头）或追加真·最终 Boss。
func _node_begin_next_act() -> void:
	if run_nodes == null:
		return
	if not ROOMS.is_empty() and bool(ROOMS[ROOMS.size() - 1].final_boss):
		return   # 已进最终 Boss：防重复追加
	var next_act: int = int(run_nodes.act) + 1
	if next_act <= int(BALANCE.run_acts):
		run_nodes.begin_act(next_act)
		current_act = next_act
		room_index = ROOMS.size() - 1
		current_room = ROOMS[room_index] if room_index >= 0 else null
		in_interroom = true
		if not _node_show_chapter(next_act):
			_node_present_current()
		return
	if should_enter_final_boss():
		var fb: RoomData = _find_final_boss()
		if fb != null:
			if not ROOMS.has(fb):
				ROOMS.append(fb)
			var idx: int = ROOMS.size() - 1
			room_index = idx
			in_interroom = false
			start_room_data(fb, idx, -1, true)
			return
	# 未集齐 12 常规首领：静默走普通整局结局，不弹任何提示
	RUN_SAVE.clear_save()
	room_flow.log_telemetry()
	_reward_system.show_meta_choice()


# 读档后恢复节点模式现场（2026-12-13 单卡确认）：
# - 岔路未选 → 歇期展示同一批候选（1/2/3 张），点击才进；
# - 固定节点尚未进入 → 回到同一张确认卡，不自动进战斗；
# - 已进入 → 重进目标房。
func _node_resume_after_load() -> void:
	if run_nodes == null:
		return
	if not ROOMS.is_empty() and int(room_index) >= 0 and int(room_index) < ROOMS.size():
		current_room = ROOMS[int(room_index)]
	var n: Dictionary = run_nodes.current_node()
	if n.is_empty():
		return
	if run_nodes.is_reel_node():
		in_interroom = true
		hud._hide_overlay()
		run_nodes.prepare_current()
		if run_nodes.route_reel != null and run_nodes.route_reel.stopped_index >= 0:
			# 停轮已锁定：强退读档直接恢复同一锁定结果，不重转、不重洗。
			run_nodes.commit_reel_result()
			if not _node_entered(n):
				_node_enter_current()
			elif int(room_index) >= 0 and int(room_index) < ROOMS.size():
				in_interroom = false
				_start_room(int(room_index))
			else:
				_node_present_current()
			return
		# 待机态 / 异常旋转中强退：同一冻结条带 + 同一 initial_phase 回待机态等待 SPIN。
		in_interroom = true
		_refresh_interroom_entry()
		invalidate_state()
		return
	if not _node_entered(n):
		in_interroom = true
		hud._hide_overlay()
		_refresh_interroom_entry()
		invalidate_state()
		return
	if int(room_index) >= 0 and int(room_index) < ROOMS.size():
		_start_room(int(room_index))
		return
	_node_present_current()


# ④ 歇页单一入口：只有这里决定「转轮 / 单卡 / 按钮 / 都不显示」。
func _refresh_interroom_entry() -> void:
	if hud == null:
		return
	if _chapter_pending_next_idx >= 0 or not in_interroom or hud.interroom_ui_blocked():
		if hud.has_method("hide_route_reel"):
			hud.hide_route_reel()
		hud.apply_interroom_entry("none")
		return
	if run_nodes == null:
		if hud.has_method("hide_route_reel"):
			hud.hide_route_reel()
		hud.apply_interroom_entry("button", "下一房")   # 旧线性模式保持原样
		return
	var n: Dictionary = run_nodes.current_node()
	if not n.is_empty() and run_nodes.is_reel_node() and not _node_entered(n):
		run_nodes.prepare_current()
		if run_nodes.route_reel != null and run_nodes.route_reel.cells.is_empty():
			hud.apply_interroom_entry("none")
			return
		if run_nodes.reel_requires_spin():
			hud.apply_interroom_entry("none")
			if hud.has_method("show_route_reel"):
				hud.show_route_reel(run_nodes.route_reel)
			return
		if hud.has_method("hide_route_reel"):
			hud.hide_route_reel()
		hud.apply_interroom_entry("cards", "", [run_nodes.fixed_node_view()], true, "确认")
		return
	if hud.has_method("hide_route_reel"):
		hud.hide_route_reel()
	if not n.is_empty() and not run_nodes.is_choice_node() and not _node_entered(n):
		hud.apply_interroom_entry("cards", "", [run_nodes.fixed_node_view()], true, "确认")
		return
	# 已选定的 choice 节点（宝箱/事件/方向战）不能在这里直接返回 none：宝箱/事件房本身
	# 就是 choice 节点，chosen >= 0 后若直接收起入口，下面按 current_room.kind
	# 给出的「继续」分支永远走不到 → 事件结算后卡死。
	var ck := String(current_room.kind) if current_room != null else ""
	match ck:
		"camp":
			hud.apply_interroom_entry("button", "挑战首领")   # 营地之后固定是 Boss
		"chest", "event":
			hud.apply_interroom_entry("button", "继续")
		_:
			hud.apply_interroom_entry("none")


# 统一线性战斗入口：显式接收当前 RoomData 与幕内难度位置。
# ria_override >= 0 时跳过「按 ROOMS 位置扫描同幕房数」的默认口径。
func start_room_data(r: RoomData, idx: int, ria_override: int = -1, is_final: bool = false) -> void:
	if r == null:
		return
	if combat != null:
		combat.presentation_begin_room()   # T3-M0：每房清零只读表现计时（不改行为）
	# M-02a（§10.2）：营地是非战斗节点——前置分流到线性营地流程，绝不进入下方建池/敌人/gimmick 逻辑，
	# 因此不触发清房金币、熟练、掉落、战后三选一、战斗回合与 DoT 结算。
	if r.kind == "camp":
		_start_linear_camp(idx)
		return
	# 新版 M-02a §3：宝箱/事件是非战斗特殊房——前置分流，绝不生成敌人/触发战斗奖励。
	if r.kind == "chest" or r.kind == "event":
		_start_linear_special(idx)
		return
	# 体验单（2026-12-11）D 组：商店房是非战斗节点——进入即开货架，离开后推进节点，
	# 绝不进入下方建池/敌人/gimmick 逻辑（否则商店房会被当成战斗房白屏）。
	if r.kind == "shop":
		_start_linear_shop(idx)
		return
	# M-02a：进入非营地房时，清掉可能残留的营地二选一弹层（bot/快速推进未点选时防遮挡）。
	if hud != null:
		hud.hide_linear_camp()
	# 进入战斗房统一退出歇期并收起歇期/路线转轮入口，杜绝节点模式战斗中强退读档后 in_interroom 残留卡死按钮。
	in_interroom = false
	_refresh_interroom_entry()
	# G7-1：每局第一房记录武器出场，供铸式行为条件解锁（跨局累计，老存档不回锁）。
	if idx == 0 and _codex != null:
		for wp in selected_loadout:
			_codex.note_style_use(String(wp))
			# G7-3 条件接线：该武器累计出场每满 5 局 → 授予 1 次定向解锁额度
			if int(_codex.style_uses_of(String(wp))) % 5 == 0:
				_career.earn_directed("weapon:%s" % String(wp).get_file().get_basename())
	room_element_mult = {}                # 元素精华：新房间失效（须在 _build_pool 之前清，否则旧房精华注入新房池）
	peaceful_win = false                  # 勇者的阴影：和解标志每房复位
	if bgm_system != null:
		bgm_system.start()   # 2026-11-23：进入战斗房 → BGM 淡入（营地/宝箱/事件房已提前分流，不会触发）
	if readability != null:
		readability.begin_room()   # 废铁改判：每房1次机会重置
	heal_consumable_used_this_room = false   # T3-J4：治疗消耗品每房一次
	if hud != null:
		hud.reset_enemy_hit_hold()        # 2026-11-16 P0：清掉上一房未释放的掉血影子值
	if damage_preview != null:
		damage_preview.reset(turn_count)  # N-03：清掉上一房残留的伤害分解账本
	mirror_dmg_mult = 1.0                   # 迷面诡匠的伤害削弱不跨房残留
	backlash_hp_pct = 0.02                  # 阶段 2：反噬代价默认 2%，由亵渎书吏覆盖为 3%
	fallback_attack_to_nonattack_overrides = 0   # W7/R2：回退房覆写计数每房清零
	_apply_charms()                         # S7：每次开房重算护符被动（含商店购入的护符）
	_build_pool(selected_loadout)           # S7：重建符号池（含商店购入的武器）
	room_index = idx
	current_room = r
	current_act = int(r.act)
	if _telemetry != null:
		_telemetry.on_room_start(r.name, int(r.act), String(r.kind))   # M1-06：TTK 观测起点；W5：按房读数开行
	enemy_name = r.name
	# ante 难度曲线：RoomData.hp/atk 视为基础值（T5：为 0 时取行为族基准），按「幕间台阶 × 幕内爬升」缩放。
	var s = _ante_scale(r, room_index, ria_override)
	current_room_ria = int(s.get("ria", ria_override))
	var base_hp: int = r.hp if r.hp > 0 else (r.archetype.hp_base if r.archetype != null else 0)
	var base_atk: int = r.atk if r.atk > 0 else (r.archetype.atk_base if r.archetype != null else 0)
	enemy_hp_max = int(round(float(base_hp) * s["hp_scale"]))
	enemy_hp = enemy_hp_max
	enemy_atk = int(round(float(base_atk) * s["atk_scale"]))
	enemy_element = r.element if r.element != "" else "none"   # 单向克制：敌人属性（仅供玩家符号克制判定）
	if _journal != null:
		_journal.note_battle_start(r)   # G5 工具：战斗开打（HP/攻已按 ante 缩放，记录真实值）
	# 护甲（扁平池）：随 ante 缩放；为 0 时取行为族护甲倾向；BOSS 机制可在此基础上成长
	var base_armor: int = r.armor if r.armor > 0 else (r.archetype.armor_base if r.archetype != null else 0)
	enemy_armor_max = int(round(float(base_armor) * s["hp_scale"])) if base_armor > 0 else 0
	enemy_armor = enemy_armor_max
	# 抗干扰（T20）：抗扰护符 降低干扰类意图（purifiable）权重，每级 -12%，最低保留 25%
	var total_resist = charm_interf_resist
	_interf_resist_rf = max(0.25, 1.0 - total_resist * 0.12) if total_resist > 0 else 1.0
	enemy_status = {}
	enemy_status_pending = {}             # 2026-11-16：DoT 相位层每房清零
	player_frost = 0                      # T30：寒霜侵蚀每房清零（BOSS 战状态，不跨房）
	frozen_cols = []                      # T30：冻结列随 frost 清零
	player_status = {}                    # 2026-08-09：玩家侧 DoT 每房清零（BOSS 战状态，不跨房）
	debuffs.reset()                       # 2026-11-12 Step 1：玩家侧减益每房清零（不跨房残留）
	player_dot_bomb_stacks = 10           # 2026-08-09：爆炸阈值回落默认（gimmick on_room_start 覆盖）
	player_buffs = {}                     # Phase C：主动技能不跨房保留
	player_shield = 0
	player_shield += _reward_system.run_shield_next   # M4：上一房奖励的结界在本房开局生效
	player_shield += charm_room_shield    # M6：守望护符每房开局护盾（无名虚空由 gimmick on_room_start 扣回）
	player_shield += growth.room_shield()   # M2-01：技艺「守势」每房开局护盾
	ward_element = "none"                 # W14-E1：守护不跨房残留
	mastery.reset_room()                  # M2-02：本房结算记录清零（熟练按房结算）
	if charm_effects != null:
		charm_effects.reset_room()         # Sprint 1A：房间级护符/遗物钩子状态不跨房残留
	_reward_system.run_shield_next = 0
	# 体验单（2026-12-10）：进房前存档。此处开局护盾已并入 player_shield、首回合未开始，
	# 读档可原样恢复「该房入口」状态；不消耗任何 RNG。
	if not _run_save_loading:
		RUN_SAVE.save_run(self, idx)
	pending_jam_reel = -1
	pending_lock_reel = -1
	pending_chaos = false
	pending_auto_stop = false
	pending_steal_reel = -1
	pending_attune = false
	pending_confuse_reel = -1
	confused_cols.clear()
	lock_cols.clear()
	pending_interf_types.clear()
	steal_all_columns = false
	enemy_stunned = 0                     # 2026-11-12 Step 2：行动失效不跨房
	enemy_vulnerable_turns = 0            # W6：敌人侧易伤不跨房
	enemy_vulnerable_taken_mult = 1.25    # 阶段 1：默认 +25%，由各房 gimmick 覆盖
	rhythm_violations.clear()             # 阶段 1：三拍规则违规只在本房累计
	operable_violations.clear()           # 阶段 1：三列可操作违规只在本房累计
	turn_damage_elems.clear()             # 2026-11-12 Step 2：元素触发记录每房清零
	turn_damage_non_fire = false          # W6：本回合是否造成过非火伤害（余烬傀儡失衡）
	turn_resolved = false                 # 2026-11-12 Step 3：debuff 计时相位
	last_enemy_intent = {}
	enemy_extra_attacks.clear()
	enemy_attack_poison = 0
	enemy_attack_pierce_pct = 0.0
	enemy_self_damage_after = 0
	# 净化完全走消耗品（净化药剂·charges 用尽即移出腰带），无需每房回满
	game_state = FlowState.PLAYING                # 必须在重建消耗品按钮前置为 playing，否则房间过渡瞬间按钮被误判为禁用
	_refresh_consumable_panel()
	turn_count = 0   # 首回合由 _begin_player_turn 统一 +1（经典回合结构：计数在回合开始）
	enemy_intent = {}
	# W2：每房清空「实际输出意图」历史（连续非攻击约束按房独立）
	intent_director.begin_room()
	hud._hide_overlay()
	reel_system.build_strips()
	reel_system.reset_grid()
	# BOSS 专属立绘（RoomData.art 数据驱动）：有 art 时旧敌人图退场 + 新图入场；无 art 恢复默认
	hud.set_enemy_art(r.art, r.art_scale)
	# S10 T2：BOSS 机制实例化（仅 BOSS 房；非 BOSS 房置 null，钩子调用处显式判空跳过）
	current_gimmick = null
	boss_atk_mult = 1.0
	boss_trash = 0
	boss_trash_purify_used = false   # W1/C5：每房一次净化额度复位
	# 课程化（2026-08-24）：精英房挂 BOSS gimmick 弱化版（mini 机制）——门控从「仅 boss」
	# 放宽为「凡配置了 gimmick_script 即实例化」；普通房不配脚本，行为不变。
	if r.gimmick_script != null:
		current_gimmick = r.gimmick_script.new()
		current_gimmick.on_room_start(self)
	if charm_effects != null:
		charm_effects.on_room_start()   # Sprint 1A：进房钩子（注意：若 gimmick 开局剥夺，封锁规则在钩子内生效）
	_begin_player_turn()
	_refresh_consumable_panel()           # 双重保险：同步按钮禁用状态与当前战斗状态
	hud._refresh_meta()
	hud._update_enemy_element()
	hud._log("▶ 进入房间 %d/%d：%s（HP %d，攻击 %d）" % [idx + 1, _run_room_total(), enemy_name, enemy_hp_max, enemy_atk])
	invalidate_state()


# Ante 难度曲线纯函数：已迁至 RunSetup.ante_scale（P2 架构还债，2026-08-24）。
# B1（2026-12-11）节点模式改为固定强度档：同幕同类型同值，不再按「幕内战斗序号」爬升。
# 2026-12-13 起实战按 NODE_RIA_TABLE（幕 × 节点）取值，最终 Boss 固定 8；
# 下面的 NODE_RIA_NORMAL/ELITE/BOSS 仅作「无节点标注」时的同类兜底，
# W12BAND 的固定平档参考（含最终 6）写死在 tools/w12_band_measure.gd，不随本表。
const NODE_RIA_NORMAL := 2
const NODE_RIA_ELITE := 4
const NODE_RIA_BOSS := 5
const NODE_RIA_FINAL := 8

# 2026-12-13 难度中档爬坡：幕 × 节点显式映射。
# 普通节点 1/2/3/6；精英节点 4/7；幕底 Boss 9；营地 8 / 幕间 5 = -1（非战斗）。
const NODE_RIA_TABLE := {
	1: {1: 2, 2: 2, 3: -1, 4: 3, 5: 4, 6: -1, 7: 4, 8: 4, 9: -1, 10: 5},
	2: {1: 3, 2: 3, 3: -1, 4: 4, 5: 5, 6: -1, 7: 5, 8: 5, 9: -1, 10: 6},
	3: {1: 4, 2: 4, 3: -1, 4: 5, 5: 6, 6: -1, 7: 6, 8: 6, 9: -1, 10: 7},
}


func node_ria_for(r: RoomData) -> int:
	if r == null:
		return -1
	if bool(r.final_boss):
		return NODE_RIA_FINAL
	var act: int = clampi(int(r.act), 1, 3)
	var idx: int = int(r.node_index)
	if idx < 0 and run_nodes != null:
		idx = int(run_nodes.index)
	var row: Dictionary = NODE_RIA_TABLE.get(act, {})
	if row.has(idx):
		return int(row[idx])
	# 无节点标注（资源直测/旧夹具）：按该幕同类最低节点档兜底。
	match String(r.kind):
		"normal":
			return int(row.get(1, NODE_RIA_NORMAL))
		"elite":
			return int(row.get(5, NODE_RIA_ELITE))
		"boss":
			return int(row.get(10, NODE_RIA_BOSS))
	return -1


func _ante_scale(r: RoomData, idx: int, ria_override: int = -1) -> Dictionary:
	if ria_override < 0 and node_mode_enabled():
		var nr := node_ria_for(r)
		if nr >= 0:
			ria_override = nr
	return run_setup.ante_scale(r, idx, ria_override)


# ---------------------------------------------------------------------------
# 新版 M-02a §3：宝箱/事件非战斗特殊房入口。步骤 2 先建最小可用骨架（进房间歇态、不软锁），
# 具体类型冻结/保密与宝箱/事件结算在步骤 3/4 填充。绝不生成敌人、不触发任何战斗奖励。
# ---------------------------------------------------------------------------
func _start_linear_special(idx: int) -> void:
	var r: RoomData = ROOMS[idx]
	_linear_special_idx = idx
	_linear_special_done = false
	room_index = idx
	current_room = r
	current_act = int(r.act)
	var params: Dictionary = r.gimmick_params
	# 段 3：线性 build_run 只建事件占位房；进入时按当前成长冻结一次，然后写回房间并立刻存档。
	# 节点模式的房间在候选生成时已冻结（pending=false），不会走到这里重 Roll。
	if r.kind == "event" and bool(params.get("pending", false)):
		params = _freeze_linear_event(int(r.act))
		r.gimmick_params = params
	# 体验单（2026-12-10）：宝箱/事件房入口存档点（冻结后写档，读档不重掷）。
	if not _run_save_loading:
		RUN_SAVE.save_run(self, idx)
	in_interroom = true
	invalidate_state()
	if r.kind == "chest":
		# T0-2：开启前只显示宝箱与「开启」按钮，不泄露物品名/品质/效果。
		# 内容已在生成时冻结（gimmick_params）；玩家主动开启后才揭示。
		# T4.1：初始层不是揭示层，三格表现只在 _linear_chest_reveal 里出现。
		hud._chest_reveal_active = false
		hud._chest_reveal_path = ""
		hud.request_special_room(r.kind, "宝箱：未开启，内容未知。点击开启揭示。", [], _linear_chest_reveal, Callable())
	elif r.kind == "event":
		if bool(params.get("settled", false)):
			hud.request_special_room(r.kind, "事件：已结算，可直接继续", [], Callable(), _linear_event_skip)
		elif bool(params.get("legacy", false)):
			# 旧档停在旧事件：实例无法结算，只展示失效说明与「放弃事件」。
			hud.show_event_v2(params, Callable(self, "event_choose"),
				Callable(), Callable(self, "event_abandon"))
		elif (params.get("options", []) as Array).is_empty():
			# 无合法选项：明确空状态，给继续入口，不空屏不软锁。
			hud.request_special_room(r.kind, "事件：没有合法选项，可直接继续", [], Callable(), _linear_event_skip)
		else:
			hud.show_event_v2(params, Callable(self, "event_choose"),
				Callable(), Callable(self, "event_abandon"))
	_refresh_interroom_entry()   # ④：弹层已开 → 歇页入口统一收起


# 段 3：线性模式按「当前玩家状态 + 特殊房随机流 + 本局已结算事件」冻结一次。
# 随机流用 run_setup.special_rng（seed/state 已随档保存），不新增全局流。
func _freeze_linear_event(act: int) -> Dictionary:
	var inst: Dictionary = EventRuntimeScript.new(self).freeze(act, run_setup.special_rng, _linear_events_used)
	if inst.is_empty():
		return {"special_kind": "event", "id": "none", "options": [], "empty": true, "pending": false}
	return inst

# 体验单（2026-12-11）D 组：商店房入口。
# 货架在候选生成时已冻结（gimmick_params.offers），进入不重掷、不改候选流。
# 离开商店 → 推进到下一个节点（不是战斗房，也不走房间歇态）。
func _start_linear_shop(idx: int) -> void:
	var r: RoomData = ROOMS[idx]
	_linear_shop_idx = idx
	_linear_shop_done = false
	room_index = idx
	current_room = r
	current_act = int(r.act)
	if not _run_save_loading:
		RUN_SAVE.save_run(self, idx)
	in_interroom = true
	_shop_system.reroll_used = 0
	_shop_system.shop_offers.clear()
	var params: Dictionary = r.gimmick_params
	for o in params.get("offers", []):
		if not (o is Dictionary):
			continue
		var p := String((o as Dictionary).get("path", ""))
		if p == "":
			continue
		var kind: String = _shop_system._shop_kind(p)
		if kind == "":
			continue
		var od: Dictionary = o
		_shop_system.shop_offers.append({
			"path": p, "kind": kind, "name": String(od.get("name", _shop_name(p, kind))),
			"price": int(od.get("price", _shop_price(kind, -1, p))), "sold": false,
			"tier": String(od.get("quality", od.get("tier", ""))),
		})
	hud._hide_overlay()
	hud._show_shop_screen()
	_refresh_interroom_entry()   # ④：货架盖住歇页 → 统一收起按钮
	invalidate_state()


# 商店房离开：只结算一次，隐藏货架并推进节点。
func _linear_shop_leave() -> void:
	if _linear_shop_done:
		return
	_linear_shop_done = true
	hud.hide_shop_screen()
	in_interroom = false
	_refresh_interroom_entry()
	if run_nodes != null:
		_node_advance_and_present()
		return
	_start_room(_linear_shop_idx + 1)


# 宝箱内容描述（揭示用；从冻结的 gimmick_params 读，不重算）。
func _linear_chest_desc(params: Dictionary) -> String:
	var cat: String = String(params.get("category", ""))
	if cat == "gold":
		return "宝箱：获得金币 +%d（无可领取物品时的兜底）" % int(params.get("fallback_gold", 0))
	var p: String = String(params.get("item_path", ""))
	var base := "宝箱：获得 %s" % _shop_name(p, cat)
	if p == "":
		return base
	if cat == "weapon":
		return base + "\n" + _weapon_info(p)
	elif cat == "passive":
		return base + "\n" + _charm_info(p)
	elif cat == "active":
		var cd = load(p)
		if cd != null:
			return base + "\n" + String(cd.description)
	return base


# 护符摘要（名称 + 品阶 + 效果描述），宝箱与商店替换弹层共用。
func _charm_info(p: String) -> String:
	var cd = load(p)
	if cd == null:
		return _shop_name(p, "passive")
	var rar := LootSourceTable.quality_label(String(cd.rarity))
	return "%s · %s：%s" % [String(cd.item_name), rar, String(cd.description)]


# T0-2 揭示阶段：玩家主动开启后，展示冻结的实际物品，等待确认。
# 不结算、不推进、不重复生成；同一冻结对象贯穿揭示/日志/入仓/入槽。
func _linear_chest_reveal(_ignored = null) -> void:
	if _linear_special_done:
		return
	var params: Dictionary = ROOMS[_linear_special_idx].gimmick_params
	var desc: String = _linear_chest_desc(params)
	var cat := String(params.get("category", ""))
	var p := String(params.get("item_path", ""))
	# T4.1（2026-12-02）：揭示阶段先给三格「转轮停下」的表现——三格都渲染同一个已冻结物品。
	# 纯表现：不重抽、不重新生成、不耗 RNG。
	hud._chest_reveal_active = true
	hud._chest_reveal_path = p
	var primary_cb: Callable = _linear_chest_open
	var primary_label := "确认继续"
	var sec_label := ""
	var sec_cb := Callable()
	if cat == "weapon" and p != "" and not selected_loadout.has(p) and not run_weapon_inventory.has(p):
		if selected_loadout.size() < _loadout_system.cat_cap("weapon"):
			primary_label = "立即装备"
			primary_cb = _linear_chest_equip_weapon
			sec_label = "收入仓库"
			sec_cb = _linear_chest_open
		else:
			primary_label = "替换当前武器"
			primary_cb = _linear_chest_choose_weapon_replace
			sec_label = "收入仓库"
			sec_cb = _linear_chest_open
	elif cat == "passive" and p != "" and not selected_charms.has(p):
		var under_max: bool = selected_charms.size() < _loadout_system.cat_max("passive")
		var can_grow: bool = selected_charms.size() < _loadout_system.cat_cap("passive") and _loadout_system.can_grow_slot("passive")
		if under_max or can_grow:
			primary_label = "佩戴护符"
			primary_cb = _linear_chest_open
		else:
			primary_label = "替换已有护符"
			primary_cb = _linear_chest_choose_charm_replace
			sec_label = "折算金币 (+%d金)" % _sell_price("passive", p)
			sec_cb = _linear_chest_open
	elif cat == "active" and p != "" and consumable_slots.size() >= CONSUMABLE_CAP:
		primary_label = "替换腰带道具"
		primary_cb = _linear_chest_choose_consumable_replace
		sec_label = "折算金币 (+%d金)" % _sell_price("active", p)
		sec_cb = _linear_chest_open
	# 主按钮走 primary_cb，开启前原始入口/无参 _linear_chest_open 语义保持不变
	hud.request_special_room("chest", desc, [], primary_cb, Callable(), primary_label, Callable(), sec_label, sec_cb)
	hud._chest_reveal_active = false


func _linear_chest_equip_weapon(_ignored = null) -> void:
	if _linear_special_done:
		return
	if _linear_special_idx < 0 or _linear_special_idx >= ROOMS.size():
		return
	var params: Dictionary = ROOMS[_linear_special_idx].gimmick_params
	var p := String(params.get("item_path", ""))
	if String(params.get("category", "")) != "weapon" or p == "":
		return
	if selected_loadout.has(p) or selected_loadout.size() >= _loadout_system.cat_cap("weapon"):
		_linear_chest_open()
		return
	_linear_special_done = true
	selected_loadout.append(p)
	_reward_system.remember_weapon(p)
	_build_pool(selected_loadout)
	hud._log("宝箱：立即装备武器 %s" % _shop_name(p, "weapon"))
	invalidate_state()
	hud._refresh_meta()
	_special_advance()


func _linear_chest_choose_weapon_replace(_ignored = null) -> void:
	if _linear_special_done or _linear_special_idx < 0 or _linear_special_idx >= ROOMS.size():
		return
	var params: Dictionary = ROOMS[_linear_special_idx].gimmick_params
	var p := String(params.get("item_path", ""))
	if p == "":
		return
	hud.request_weapon_replace("宝箱：替换武器", _weapon_info(p), func(old_path: String) -> void:
		if _linear_special_done:
			return
		var slot := slot_of(old_path)
		if slot < 0 or not selected_loadout.has(old_path):
			return
		_linear_special_done = true
		var old_name := _shop_name(old_path, "weapon")
		var ok := replace_weapon_at_slot(slot, p)
		if not ok:
			_linear_special_done = false
			_linear_chest_reveal()
			return
		_reward_system.remember_weapon(p)
		hud._log("宝箱：替换武器 %s → %s（旧武器保留在本局仓库）" % [old_name, _shop_name(p, "weapon")])
		invalidate_state()
		hud._refresh_meta()
		_special_advance(), p, func() -> void:
			# 取消只回揭晓层：不置 _linear_special_done、不重抽、不推进
			_linear_chest_reveal())


func _linear_chest_choose_charm_replace(_ignored = null) -> void:
	if _linear_special_done or _linear_special_idx < 0 or _linear_special_idx >= ROOMS.size():
		return
	var params: Dictionary = ROOMS[_linear_special_idx].gimmick_params
	var p := String(params.get("item_path", ""))
	if p == "":
		return
	var cands: Array = []
	for cp in selected_charms:
		var sp := String(cp)
		var cd = load(sp)
		cands.append({
			"path": sp,
			"name": String(cd.item_name) if cd != null else sp.get_file().get_basename(),
			"desc": String(cd.description) if cd != null else "",
		})
	hud.request_charm_replace("宝箱：替换护符", _charm_info(p), cands, func(old_path: String) -> void:
		if _linear_special_done or not selected_charms.has(old_path):
			return
		_linear_special_done = true
		var idx := selected_charms.find(old_path)
		selected_charms[idx] = p
		_reward_system.remember_charm(p)
		_apply_charms()
		hud._log("宝箱：替换护符 %s → %s" % [_shop_name(old_path, "passive"), _shop_name(p, "passive")])
		invalidate_state()
		hud._refresh_meta()
		_special_advance(), func() -> void:
			# 取消只回揭晓层：不吞宝箱、不推进、不重抽
			_linear_chest_reveal())

func _consumable_item_info(path: String) -> String:
	var cd = load(path) if path != "" else null
	if cd == null:
		return _shop_name(path, "active")
	return "%s：%s（%d 次）" % [String(cd.item_name), String(cd.description), int(cd.charges)]


func _consumable_replace_cands() -> Array:
	var out: Array = []
	for slot in consumable_slots:
		var sp := String(slot.get("path", ""))
		var cd = load(sp) if sp != "" else null
		out.append({
			"uid": String(slot.get("uid", "")),
			"name": String(cd.item_name) if cd != null else _shop_name(sp, "active"),
			"charges": int(slot.get("charges", 0)),
			"desc": String(cd.description) if cd != null else "",
		})
	return out


func _linear_chest_choose_consumable_replace(_ignored = null) -> void:
	if _linear_special_done or _linear_special_idx < 0 or _linear_special_idx >= ROOMS.size():
		return
	var params: Dictionary = ROOMS[_linear_special_idx].gimmick_params
	var p := String(params.get("item_path", ""))
	var cd: ItemData = load(p) if p != "" else null
	if cd == null:
		return
	hud.request_consumable_replace("宝箱：替换腰带道具", _consumable_item_info(p), _consumable_replace_cands(),
		func(old_uid: String) -> void:
			if _linear_special_done:
				return
			var idx := -1
			for i in range(consumable_slots.size()):
				if String(consumable_slots[i].get("uid", "")) == old_uid:
					idx = i
					break
			if idx < 0:
				return
			_linear_special_done = true
			_consumable_uid += 1
			consumable_slots[idx] = {
				"path": p, "item_id": cd.item_id, "charges": cd.charges, "uid": "c%d" % _consumable_uid}
			if not meta["owned_consumables"].has(p):
				meta["owned_consumables"].append(p)
			_refresh_consumable_panel()
			hud._log("宝箱：原位替换腰带道具 → %s" % String(cd.item_name))
			invalidate_state()
			hud._refresh_meta()
			_special_advance(), func() -> void:
				if not _linear_special_done:
					_linear_chest_reveal())


# 宝箱确认：只结算一次，授予冻结物品，随后直接进下一房。武器进仓库不强制换装。
# 直接调用（既有测试/工具路径）也只结算一次。
func _linear_chest_open(_ignored = null) -> void:
	if _linear_special_done:
		return
	_linear_special_done = true
	var params: Dictionary = ROOMS[_linear_special_idx].gimmick_params
	var cat: String = String(params.get("category", ""))
	var p: String = String(params.get("item_path", ""))
	var msg: String = ""
	if cat == "gold" or p == "":
		var g: int = int(params.get("fallback_gold", 15))
		gold += g
		msg = "宝箱：金币兜底 +%d" % g
	elif cat == "weapon":
		if selected_loadout.has(p) or run_weapon_inventory.has(p):
			# 跨节点冻结后中途已获同武器：按既有重复武器规则转熟练（已装备）或折算金币（仓库）。
			if selected_loadout.has(p) and mastery != null:
				var wd = load(p)
				var wr := String(wd.rarity) if wd != null else "common"
				var m := int(BALANCE.loot_duplicate_mastery.get(wr, 1))
				mastery.grant_points(p, m)
				msg = "宝箱：重复武器 %s，转化熟练 +%d" % [_shop_name(p, "weapon"), m]
			else:
				var w_refund := _sell_price("weapon", p)
				gold += w_refund
				msg = "宝箱：武器已入仓库，折算金币 +%d" % w_refund
		else:
			_reward_system.remember_weapon(p)   # 只进本局仓库，不强制装备
			msg = "宝箱：获得 %s（已入本局武器仓库）" % _shop_name(p, "weapon")
	elif cat == "passive":
		# 与正常获取路径同口径：按当前可用槽位（cat_max）判断，未到硬天花板才扩槽；
		# append 后写来源并 _apply_charms() 刷新被动，避免「卡面持有/槽位上限/实际效果」不一致。
		if selected_charms.has(p):
			gold += _sell_price("passive", p)
			msg = "宝箱：护符已持有，折算金币"
		elif selected_charms.size() >= _loadout_system.cat_max("passive"):
			var cap: int = int(_loadout_system.cat_cap("passive"))
			if selected_charms.size() < cap and _loadout_system.can_grow_slot("passive"):
				_loadout_system.grow_slot("passive")
			else:
				gold += _sell_price("passive", p)
				msg = "宝箱：护符槽已满，折算金币"
		if msg == "":
			selected_charms.append(p)
			_reward_system.remember_charm(p)
			_apply_charms()
			msg = "宝箱：获得护符 %s（已生效）" % _shop_name(p, "passive")
	elif cat == "active":
		var cd = load(p)
		if cd != null and consumable_slots.size() < CONSUMABLE_CAP:
			_consumable_uid += 1
			consumable_slots.append({"path": p, "item_id": cd.item_id, "charges": cd.charges,
				"uid": "c%d" % _consumable_uid})
			msg = "宝箱：获得 %s（入腰带）" % String(cd.item_name)
		else:
			var refund := _sell_price("active", p)
			gold += refund
			msg = "宝箱：腰带不可用，折算金币 +%d" % refund
	else:
		msg = "宝箱：内容失效，折算金币"
	hud._log(msg)
	invalidate_state()
	hud._refresh_meta()
	_special_advance()

# ---------------------------------------------------------------------------
# 事件系统段 3：控制器入口（唯一事件路径）。UI 通过 HUD.show_event_v2 回调进入。
# 冻结实例来自当前事件房 gimmick_params；候选/进房/重开/读档都不重掷。
# ---------------------------------------------------------------------------

# 当前事件实例（只读引用；调用方不得修改）。非事件房/空参数返回 {}。
func event_instance() -> Dictionary:
	if current_room == null or String(current_room.kind) != "event":
		return {}
	var params = current_room.gimmick_params
	if not (params is Dictionary) or (params as Dictionary).is_empty():
		return {}
	return params


# 选项 i 的合法目标（冻结快照，只读副本）。
func event_targets(option_index: int) -> Array:
	var inst := event_instance()
	var tc = inst.get("target_candidates", [])
	if option_index < 0 or option_index >= (tc as Array).size():
		return []
	return ((tc as Array)[option_index] as Array).duplicate(true)


# 确认选项：目标必须命中冻结 target_candidates；支付 + apply 成功才推进并记 used。
# 失败不推进、不扣费（runtime 失败会退款），可重新选择；重复调用由 settled 拒绝。
func event_choose(option_index: int, target: Dictionary = {}) -> Dictionary:
	if _linear_special_done:
		return {"ok": false, "reason": "already_settled"}
	var inst := event_instance()
	if inst.is_empty():
		return {"ok": false, "reason": "no_instance"}
	var res: Dictionary = EventRuntimeScript.new(self).apply(inst, option_index, target)
	if not bool(res.get("ok", false)):
		hud._log("事件：" + _event_fail_text(String(res.get("reason", ""))) + "（未推进，可重选）")
		return res
	_linear_special_done = true
	var text := String(res.get("text", "事件已结算"))
	hud._log(text)
	if _journal != null:
		_journal.note_special("event", text)
	var eid := String(inst.get("id", ""))
	if run_nodes != null:
		run_nodes.mark_event_used(eid)
	elif eid != "" and not _linear_events_used.has(eid):
		_linear_events_used.append(eid)
	invalidate_state()
	hud._refresh_meta()
	if not _run_save_loading:
		RUN_SAVE.save_run(self, _linear_special_idx)   # 已结算状态入档，读档不重复结算
	_special_settle()
	return res


# 放弃：不支付、不获得、不记 used；标记已展示（节点本幕不再出现），推进并只结算一次。
func event_abandon() -> Dictionary:
	if _linear_special_done:
		return {"ok": false, "reason": "already_settled"}
	var inst := event_instance()
	if inst.is_empty():
		return {"ok": false, "reason": "no_instance"}
	var res: Dictionary = EventRuntimeScript.new(self).abandon(inst)
	if not bool(res.get("ok", false)):
		hud._log("事件：" + _event_fail_text(String(res.get("reason", ""))) + "（未推进）")
		return res
	_linear_special_done = true
	if run_nodes != null:
		run_nodes.mark_event_seen(String(inst.get("id", "")))
	hud._log("事件：放弃事件，无收益无代价")
	if _journal != null:
		_journal.note_special("event", "放弃")
	if not _run_save_loading:
		RUN_SAVE.save_run(self, _linear_special_idx)   # 已放弃状态入档，读档不重复结算
	_special_settle()
	return res


func _event_fail_text(reason: String) -> String:
	match reason:
		"legacy_event":
			return "旧事件仅支持放弃"
		"already_settled":
			return "事件已结算"
		"invalid_target":
			return "目标不合法"
		"bad_option":
			return "选项不合法"
		"no_instance":
			return "当前没有事件"
		"hp", "gold":
			return "支付不足"
	return reason if reason != "" else "结算失败"


# 事件无可选项/已结算时直接继续。
func _linear_event_skip(_ignored = null) -> void:
	if _linear_special_done:
		return
	_linear_special_done = true
	hud._log("事件：无合法选项，直接继续")
	_special_settle()

# 宝箱后直接进下一房；事件后进房间歇态（让玩家看到结果再决定商店/下一房）。
func _special_advance() -> void:
	hud.hide_special_room()
	in_interroom = false
	if run_nodes != null:
		_node_advance_and_present()   # B1：节点模式按节点推进，不按下标 +1
		return
	_start_room(_linear_special_idx + 1)

func _special_settle() -> void:
	hud.hide_special_room()
	in_interroom = true
	_refresh_interroom_entry()
	hud._log("特殊房结算完成：可进入下一节点" if run_nodes != null else "特殊房结算完成：可开商店，或进入下一房")


# ---------------------------------------------------------------------------
# M-02a（§10.2）：Boss 前线性营地——非战斗节点，二选一（休整 / 整理）。
# 只复用现有回血与 StripTrimSystem，不新增系统；绝不触发清房金币/熟练/掉落/Draft/战斗结算。
# 选择完成后进入房间歇态（可开商店 / 下一房进真 Boss）；只结算一次（_linear_camp_done 守卫）。
# ---------------------------------------------------------------------------
func _start_linear_camp(idx: int) -> void:
	_linear_camp_idx = idx
	_linear_camp_done = false
	_linear_camp_op_granted = false   # T0-1：每次进营地先清零，下面是本次唯一授予点
	room_index = idx
	current_room = ROOMS[idx]
	current_act = int(ROOMS[idx].act)
	# 体验单（2026-12-10）：营地入口存档点（营地是非战斗节点，休整选择在恢复后重新呈现）。
	if not _run_save_loading:
		RUN_SAVE.save_run(self, idx)
	# 营地是歇态：启用商店/下一房按钮，不重置本局成长。
	in_interroom = true
	_shop_system.reroll_used = 0
	hud._hide_overlay()
	var heal_need: int = maxi(0, player_hp_max - player_hp)
	# 整理可用性：授予 1 次后有合法候选（符号可减或技能可卸）才算可整理，不给假选项。
	_trim.grant(1)
	_linear_camp_op_granted = true   # T0-1：本次机会已入池；整理消耗或结算回收前保持挂起
	var can_trim: bool = not _trim.candidates().is_empty()
	if not can_trim:
		_trim.granted = maxi(0, _trim.granted - 1)   # 无候选则收回授予，避免残留次数
		_linear_camp_op_granted = false              # 授予已撤回，无需再回收
	_open_camp_main_dialog()
	_refresh_interroom_entry()   # ④：营地弹层已开 → 歇页入口统一收起
	invalidate_state()


# 营地主弹层（休整 / 整理 / ⚒ 锻造 三选一）统一刷新入口：取消返回与初次进入共用。
func _open_camp_main_dialog() -> void:
	if _linear_camp_done or hud == null:
		return
	var heal_need: int = maxi(0, player_hp_max - player_hp)
	var can_trim: bool = _trim.granted > 0 and not _trim.candidates().is_empty()
	var fopts: Array = _camp_forge_options()
	hud.request_linear_camp(can_trim, mini(heal_need, int(ceil(float(player_hp_max) * 0.25))),
		_linear_camp_rest, _linear_camp_trim, _linear_camp_continue,
		_linear_camp_forge, not fopts.is_empty())


# 锻造子选择数据：按当前主手（槽 0）/ 副手（槽 1）遍历 mastery.imprint_choices，直接取新幅度描述。
func _camp_forge_options() -> Array:
	var out: Array = []
	if mastery == null or selected_loadout.is_empty():
		return out
	var n_slots: int = mini(2, selected_loadout.size())
	for slot_i in range(n_slots):
		var p := String(selected_loadout[slot_i])
		var tag := "主手" if slot_i == 0 else "副手"
		var wt: Array = mastery.imprint_choices(p)
		var sym_p := ""
		for c in wt:
			var cid := String((c as Dictionary).get("id", ""))
			var use_sym := ""
			if cid == "tune":
				if sym_p == "":
					sym_p = String(mastery.tune_target(p).get("sym", ""))
				use_sym = sym_p
			out.append({
				"slot": slot_i, "slot_tag": tag, "path": p, "id": cid, "sym": use_sym,
				"name": String(c.get("name", cid)),
				"desc": String(c.get("desc", "")),
				"label": "[%s] %s · %s：%s" % [tag, mastery.display_name(p), String(c.get("name", cid)), String(c.get("desc", ""))],
			})
	return out


func _linear_camp_forge() -> void:
	if _linear_camp_done or hud == null:
		return
	var fopts: Array = _camp_forge_options()
	if fopts.is_empty():
		return
	hud.request_linear_camp_forge(fopts, _linear_camp_forge_pick, _linear_camp_forge_back)


func _linear_camp_forge_back() -> void:
	if _linear_camp_done:
		return
	_open_camp_main_dialog()


func _linear_camp_forge_pick(fo: Dictionary) -> bool:
	if _linear_camp_done or mastery == null:
		return false
	var p := String(fo.get("path", ""))
	var cid := String(fo.get("id", ""))
	var sym := String(fo.get("sym", ""))
	if p == "" or cid == "" or not selected_loadout.has(p):
		return false
	if not mastery.choose(p, cid, sym):
		return false
	_build_pool(selected_loadout)
	hud._log("⚒ 营地锻造：%s" % String(fo.get("label", "%s · %s" % [mastery.display_name(p), cid])))
	hud._refresh_meta()
	_linear_camp_settle()
	return true


# 休整：恢复 25% 最大 HP，满血显示无需恢复。
func _linear_camp_rest() -> void:
	if _linear_camp_done:
		return
	var heal := int(ceil(float(player_hp_max) * 0.25))
	var before := player_hp
	player_hp = mini(player_hp_max, player_hp + heal)
	if _telemetry != null:
		_telemetry.on_heal(player_hp - before, 0, "camp")   # T1.8 分来源观测
	hud._log("营地休整：HP %d/%d → %d/%d（+%d）" % [before, player_hp_max, player_hp, player_hp_max, player_hp - before])
	_linear_camp_settle()


# 整理：弹出现有精简弹层（已 grant 1 次），选一个或多个候选后回调推进。
# 取消不推进、不结算（done_cb(false) → 重开营地三选一）。
func _linear_camp_trim() -> void:
	if _linear_camp_done:
		return
	hud.show_trim_dialog(_linear_camp_trim_done)


func _linear_camp_trim_done(success: bool) -> void:
	if _linear_camp_done:
		return
	if not success:
		# 取消：不消耗次数、不回收机会，重开营地三选一（未结算、不推进）。
		# 本次机会仍挂起，最终选择休整/继续时在 settle 统一回收。
		_open_camp_main_dialog()
		return
	# 整理成功：本次机会已被 apply() 消耗（used+1），清除挂起标记，结算时不再回收。
	_linear_camp_op_granted = false
	_linear_camp_settle()


# 直接继续（不选择）：不空屏、不软锁。
func _linear_camp_continue() -> void:
	if _linear_camp_done:
		return
	hud._log("营地：直接继续")
	_linear_camp_settle()


# 营地结算收口（仅一次）：进入房间歇态，可开商店或直接进下一房（真 Boss）。
# 注意：这里只做 UI/流程推进，不调用任何战后奖励、熟练、掉落或战斗结算函数。
func _linear_camp_settle() -> void:
	if _linear_camp_done:
		return
	_linear_camp_done = true
	hud.hide_linear_camp()             # 结算即收起营地弹层，后面的确认卡/商店不被遮挡
	# T0-1：本次营地机会若未被整理消耗（休整/继续，含取消后休整/继续），回收这一份。
	# 只减 granted 一份、不碰 used：玩家自有来源的剩余次数保持不变。
	if _linear_camp_op_granted:
		_trim.granted = maxi(0, _trim.granted - 1)
		_linear_camp_op_granted = false
	invalidate_state()
	hud._refresh_meta()
	if run_nodes == null:
		_roll_shop()                       # 仅 legacy：营地后可开现有商店（每房一次货架）
	if run_nodes != null:
		_node_advance_and_present()
		hud._log("营地结束：点击「挑战首领」进入本幕 Boss")
		return
	_refresh_interroom_entry()         # 旧线性模式保持按钮
	hud._log("营地结束：可开商店，或进入本幕 Boss")


# 营地货架：武器 / 护符 / 消耗品各 1（护符排除信物与本局已带）。
func _roll_camp_offers() -> Array:
	var out: Array = []
	var weapons: Array = []
	for p in WEAPON_POOL:
		# T3 阶段 1：营地补给属于新获取路径，归档武器不上架。
		var wd0 = load(String(p))
		if wd0 != null and wd0.get("archived") == true:
			continue
		if _unlock_system != null and not _unlock_system.is_unlocked("weapon", String(p)):
			continue
		weapons.append(String(p))
	if not weapons.is_empty():
		out.append(_camp_offer(String(_reward_system.acq_weighted_pick(weapons)), "weapon"))
	var charms: Array = []
	for p in ITEM_POOL:
		var d = load(p)
		if d is ItemData and String(d.category) == "passive" and not selected_charms.has(String(p)) \
			and not _meta_store._is_boss_relic(d, String(p)):
			if _unlock_system != null and not _unlock_system.is_unlocked("passive", String(p)):
				continue
			charms.append(String(p))
	if not charms.is_empty():
		out.append(_camp_offer(String(_reward_system.acq_weighted_pick(charms)), "passive"))
	var items: Array = []
	for p in ITEM_POOL:
		var d = load(p)
		if d is ItemData and String(d.category) == "active":
			items.append(String(p))
	if not items.is_empty():
		out.append(_camp_offer(String(_reward_system.acq_weighted_pick(items)), "active"))
	return out


func _camp_offer(path: String, kind: String) -> Dictionary:
	return {"path": path, "kind": kind, "name": _shop_name(path, kind),
		"price": _shop_price(kind, -1, path), "sold": false}


func _camp_buy(offer: Dictionary) -> void:
	if offer.is_empty() or bool(offer.get("sold", false)):
		return
	var price := int(offer.get("price", 0))
	if gold < price:
		hud._log("金币不足（需 %d）" % price)
		return
	var p := String(offer.get("path", ""))
	var kind := String(offer.get("kind", ""))
	if kind == "weapon" and selected_loadout.size() >= _loadout_system.cat_cap("weapon") and not selected_loadout.has(p):
		hud.hide_camp_supply()
		hud.request_weapon_replace("营地补给：替换武器", _weapon_info(p),
			func(old_path: String) -> void: _camp_buy_replace(offer, old_path), p,
			func() -> void: _camp_reopen())
		return
	_shop_system.on_shop_buy_pressed(offer, "camp")
	_after_shop_change()
	_camp_finish()


func _camp_buy_replace(offer: Dictionary, old_path: String) -> void:
	_shop_system.on_shop_buy_replace_pressed(offer, old_path, "camp")
	_after_shop_change()
	_camp_finish()


func _camp_reopen() -> void:
	# 替换取消：重新打开同一份营地补给，不重新抽取。
	hud.request_camp_supply(_camp_offers, _camp_buy, _camp_leave)


func _camp_leave() -> void:
	_camp_finish("营地：未购买，继续前进")


func _camp_finish(msg: String = "营地：补给结束") -> void:
	hud.hide_camp_supply()
	hud._log(msg)
	invalidate_state()
	hud._refresh_meta()


func _begin_player_turn() -> void:
	turn_flow.begin_player_turn()


# 勇者的阴影 P3：非暴力和解通关（gimmick 调用）——已迁 TurnFlow（P2 架构还债，2026-08-24）。
func resolve_peaceful_win() -> void:
	turn_flow.resolve_peaceful_win()


# T20：加权抽取意图（已迁至 StatusSystem.roll_intent，2026-08-09）
func _roll_intent(room: RoomData) -> Dictionary:
	return status_system.roll_intent(room)


# W1/C3（2026-12-06）：强化倍率必须落到攻击行动上。
# 旧实现里 gimmick 只设 boss_atk_mult、意图仍可能抽到干扰/非攻击：倍率在 enemy_deal_damage 之外
# 没有任何消费点（纯空转），还会打一行「敌人攻击 ×1.5」的误导日志——原反馈 #10「迷宫低语者偏弱」的直接根因。
# 口径（W0 §6）：仅当本回合是「强化」（boss_atk_mult > 1.0）时兜底把非攻击意图升级为直接攻击；
# 阶段减益（< 1.0）不改意图，避免误伤设计好的低攻干扰拍。不消耗 RNG。
# W2（2026-12-06）：C3 已并入 IntentDirector.finalize（同一顺序：白名单 → 强化兜底 → 连续非攻击）；
# 本方法保留为公开入口（W1 契约测试直接调用），内部委托，行为与 W1 一致。
func _enforce_attack_mult_intent() -> void:
	enemy_intent = intent_director.finalize(enemy_intent)


# ---------------------------------------------------------------------------
# W3（2026-12-06）：轻量干扰统一入口与禁搭校验。
# gimmick / enemy_system 只调 request_*，不直写 pending_*；这样「置位 → 下回合生效 → 回合末清除」
# 与禁搭校验只有一个观测点。列号仍由宣告期决定（declared_reel / 机制指定），不新增 RNG。
# ---------------------------------------------------------------------------
# 旧「全列夺轮」配置已删除；该标志供禁搭校验第 6 条静态识别（生产恒 false）。
var steal_all_columns := false


func _note_interf(t: String) -> void:
	if not pending_interf_types.has(t):
		pending_interf_types.append(t)
	# W5：干扰置位数（request_* 统一入口；净化/生效另有独立计数）
	if _telemetry != null:
		_telemetry.on_interf_cast(t)


func request_jam(col: int) -> void:
	pending_jam_reel = clampi(col, 0, REELS - 1)
	_note_interf("jam")


func request_lock(col: int) -> void:
	pending_lock_reel = clampi(col, 0, REELS - 1)
	_note_interf("lock")


func request_steal(col: int) -> void:
	pending_steal_reel = clampi(col, 0, REELS - 1)
	pending_auto_stop = true   # 兼容镜像：旧诊断/断言读它；W3 起 reel_system 不再据此逐列停
	_note_interf("steal")


func request_scramble() -> void:
	pending_chaos = true
	_note_interf("scramble")


# W4（2026-12-06）：同调——宣告下一回合「仅有效三连」完整生效。无列号；不消耗 RNG。
func request_attune() -> void:
	pending_attune = true
	_note_interf("attune")


# W4（2026-12-06）：混乱——标记一列（持续一个行动回合）。confused_cols 同步派生，供结算/HUD 直接读取。
func request_confuse(col: int) -> void:
	var c := clampi(col, 0, REELS - 1)
	pending_confuse_reel = c
	confused_cols.clear()
	confused_cols.append(c)
	_note_interf("confuse")


# 上一回合遗留的干扰 pending 在敌人行动开始时兜底清除。
# jam/lock 正常路径下已在落子/finish_spin 消费即清（幂等）；这里覆盖「整轮未消费」的残留，
# 保证 W3 §3.6「置位 → 下一回合生效 → 回合末清除」不会跨回合累积。
# 选「敌人行动开头」而不是字面「行动结束后」：行动末尾的 _do_* 会置位新 pending，
# 末尾清会误清新值；行动开头清等价于上一回合已结束，且不会碰新置位。
# W4：同调/混乱同走此清除点——同调覆盖免费重转（free_spin 不再触发敌人行动，故 pending 仍在），
# 混乱在 evaluate 之后才被清，SPIN 期间全程可见。
func clear_interference_pending() -> void:
	pending_chaos = false
	pending_steal_reel = -1
	pending_auto_stop = false
	pending_jam_reel = -1
	pending_lock_reel = -1
	pending_attune = false
	pending_confuse_reel = -1
	confused_cols.clear()
	pending_interf_types.clear()


# 禁搭校验用的「当前挂起集合」：以实际 pending 字段为准（不依赖 pending_interf_types，
# 净化可以在中途清字段而列表仍有旧值——W4 的运行时规则必须读真实状态）。
func _collect_pending_interf() -> Array[String]:
	var all: Array[String] = []
	for t in pending_interf_types:
		var ct := status_system.canonical_intent_id(String(t))
		if not all.has(ct):
			all.append(ct)
	if int(pending_jam_reel) >= 0 and not all.has("jam"):
		all.append("jam")
	if int(pending_lock_reel) >= 0 and not all.has("lock"):
		all.append("lock")
	if bool(pending_chaos) and not all.has("scramble"):
		all.append("scramble")
	if int(pending_steal_reel) >= 0 and not all.has("steal"):
		all.append("steal")
	if bool(pending_attune) and not all.has("attune"):
		all.append("attune")
	if int(pending_confuse_reel) >= 0 and not all.has("confuse"):
		all.append("confuse")
	return all


# W3 §3.7：禁搭校验（空数组 = 合法）。在意图定稿后、SPIN 前调用；运行时只报不拦（W0 §6 冻结表）。
# 1 同调＋强控制 / 2 混乱＋夺轮 / 3 混乱＋目盲 / 4 锁轮＋夺轮同列 / 5 乱权＋目盲 /
# 6 全列夺轮＋注废（静态）/ 7 干扰＋已预告直接攻击=允许 / 8 连续两拍各带一类干扰（上一拍仍挂起才算）。
func validate_interference_stack() -> Array[String]:
	var v: Array[String] = []
	var all := _collect_pending_interf()
	var intent_t := String(enemy_intent.get("type", ""))
	var canon := status_system.canonical_intent_id(intent_t)
	if _is_interf(canon) and not all.has(canon):
		all.append(canon)
	if all.has("attune") and _has_strong_control(all):
		v.append("同调＋强控制")
	if all.has("confuse") and all.has("steal"):
		v.append("混乱＋夺轮")
	if all.has("confuse") and debuffs != null and debuffs.has("blind"):
		v.append("混乱＋目盲")
	if all.has("lock") and all.has("steal") and int(pending_lock_reel) == int(pending_steal_reel):
		v.append("锁轮＋夺轮同列")
	if all.has("scramble") and debuffs != null and debuffs.has("blind"):
		v.append("乱权＋目盲")
	if steal_all_columns and all.has("jam"):
		v.append("全列夺轮＋注废")
	# 8：上一拍执行的是干扰，且该干扰仍挂起（未被消费/净化），本拍又引入另一类干扰。
	var prev: Array = intent_director.history_summary().get("last_types", [])
	if not prev.is_empty():
		var prev_t := status_system.canonical_intent_id(String(prev[prev.size() - 1]))
		var cur := _primary_interf(all)
		if _is_interf(prev_t) and cur != "" and cur != prev_t and _is_pending_type(prev_t):
			v.append("连续两拍各带一类干扰")
	return v


# 阶段 1 §3.5（2026-12-14）：三列可操作底线——冻结/注废/锁轮/夺轮/混乱的目标列并集
# 不得覆盖全部三列。只报不拦；由 ACT1 全局契约测试驱动真实盘面后断言为空。
func validate_operable_columns() -> Array[String]:
	var v: Array[String] = []
	var cols: Dictionary = {}
	for c in frozen_cols:
		cols[int(c)] = true
	for c in [pending_jam_reel, pending_lock_reel, pending_steal_reel, pending_confuse_reel]:
		if int(c) >= 0:
			cols[int(c)] = true
	for c in confused_cols:
		cols[int(c)] = true
	var valid: Dictionary = {}
	for c in cols.keys():
		if int(c) >= 0 and int(c) < REELS:
			valid[int(c)] = true
	if valid.size() >= REELS:
		v.append("三列同时不可操作")
	return v


func _is_interf(t: String) -> bool:
	return t in ["jam", "lock", "scramble", "steal", "attune", "confuse"]


func _has_strong_control(types: Array[String]) -> bool:
	for t in ["jam", "lock", "scramble", "steal"]:
		if types.has(t):
			return true
	return false


func _primary_interf(types: Array[String]) -> String:
	for t in ["attune", "confuse", "scramble", "steal", "lock", "jam"]:
		if types.has(t):
			return t
	return ""


func _is_pending_type(t: String) -> bool:
	match t:
		"jam": return int(pending_jam_reel) >= 0
		"lock": return int(pending_lock_reel) >= 0
		"scramble": return bool(pending_chaos)
		"steal": return int(pending_steal_reel) >= 0
		"attune": return bool(pending_attune)
		"confuse": return int(pending_confuse_reel) >= 0
	return false



func _on_spin_pressed() -> void:
	turn_flow.on_spin_pressed()   # 协程体在 TurnFlow（fire-and-forget，调用方不 await——语义同前）


# SPIN 按钮：旋转中=停止下一列，否则开始旋转。
func _on_spin_button_pressed() -> void:
	if reel_system.spinning:
		_stop_next_column()
	else:
		_on_spin_pressed()


# 停下一列（SPIN 按钮与空格共用）。
func _stop_next_column() -> void:
	reel_system.stop_next_reel()


# 点击某列直接锁定该列（旋转中有效）。
func _on_reel_clicked(r: int) -> void:
	if not reel_system.spinning or reel_system.reel_stopped[r]:
		return
	reel_system.lock_reel(r)


# 重转卷轴：免费重转一次（不触发敌人回合）
func _free_spin() -> void:
	turn_flow.free_spin()


func _intent_name(t: String) -> String:
	return status_system.intent_name(t)


# ---------------------------------------------------------------------------
# M6 消耗品：战斗中主动使用（2026-08-09 逻辑已迁至 ConsumableSystem，此处仅留信号转发）
# ---------------------------------------------------------------------------
# 4 格子（2x2）由 HUD 自管，本函数只触发刷新同步状态（不增删 cell，charges 用尽直接移出 slots 即可）
func _refresh_consumable_panel() -> void:
	hud._refresh_consumable_panel()


func _on_consumable_pressed(uid: String) -> void:
	consumable_system.use(uid)


func _on_overlay_button_pressed() -> void:
	room_flow.on_overlay_button_pressed()


# ---------------------------------------------------------------------------
# 结算与属性聚合已拆分至 CombatSystem（scripts/battle/combat_system.gd，2026-08-09）：
#   contribute / push_dmg_line / evaluate / agg_* / grant_buff / tick_buffs /
#   enemy_deal_damage / apply_enemy_damage / on_counter / tick_status
# 本控制器仅保留流程编排（_enemy_turn / _buff_summary / 状态工具）。

# ---------------------------------------------------------------------------
# Phase C 主动增益：符号自描述（sym.buff_effect / buff_value / buff_turns），零查表
# player_buffs: SymbolData -> 剩余回合数
# ---------------------------------------------------------------------------
func _buff_summary() -> String:
	return BattleMath.buff_summary(player_buffs)


func _status_def(st: String) -> StatusDef:
	return status_system.status_def(st)


# ---------------------------------------------------------------------------
# 表现刷新
# ---------------------------------------------------------------------------
func _input(event) -> void:
	if in_loadout:
		return
	# M-02b：章节头期间吞掉全局快捷键（空格/回车/F8），避免隔着屏开转
	if _chapter_intro != null and _chapter_intro.visible:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F8:
		if readability != null:
			readability.cycle_preset()   # P1：战斗内快速切换 control / readable 做 A/B
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_SPACE:
		if reel_system.spinning:
			_stop_next_column()
		else:
			_on_spin_pressed()
	# N-04：演出中按回车快速跳过（只跳演出等待，不跳结算/RNG）。_busy 期间才响应，
	# 避免与停轮/SPIN 的空格输入冲突。
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ENTER:
		if _busy:
			presentation_skip = true


# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# P0-1（2026-12-28）：无封顶递增重击（取代旧 W5 软狂暴；禁止与旧 enrage 叠乘，因纯 turn_count 推导天然单源）。
# 普通：第 7 回合起 lv=floor((turn-start)/2)+1（无上限），每级 +35%；
# 精英：第 9 回合起，每级 +30%；Boss（常规 Boss + hero_shadow P1/P2）：第 11 回合起，每级 +20%。
# RoomData.enrage_start_turn > 0 仍可覆盖起算回合；等级只由 turn_count 推导（阶段切换/gimmick 钩子无法重置）。
# 勇者的阴影 P3 和平阶段显式豁免：enrage_level=0 / enrage_mult=1.0 / enrage_pierce_pct=0.0。
# ---------------------------------------------------------------------------
const ENRAGE_DEFAULT_START := {"normal": 7, "elite": 9, "boss": 11}
const ENRAGE_STEP := {"normal": 0.35, "elite": 0.30, "boss": 0.20}


func _enrage_room() -> RoomData:
	if current_room != null:
		return current_room
	if room_index >= 0 and room_index < ROOMS.size():
		return ROOMS[room_index] as RoomData
	return null


# 勇者的阴影 P3 和平豁免：peaceful_win / 和平 none 拍 / current_gimmick._phase3 任一成立即豁免。
func _enrage_p3_exempt() -> bool:
	if peaceful_win:
		return true
	if enemy_intent is Dictionary and enemy_intent.get("peace", false) == true:
		return true
	if current_gimmick != null and current_gimmick.get("_phase3") == true:
		return true
	return false


# 起算回合：0 = 按 kind 默认（normal 7 / elite 9 / boss 11）；非战斗 kind 恒 0。
func enrage_start_turn() -> int:
	var r := _enrage_room()
	if r == null:
		return 0
	var kind := String(r.kind)
	if not ENRAGE_DEFAULT_START.has(kind):
		return 0
	if int(r.enrage_start_turn) > 0:
		return int(r.enrage_start_turn)
	return int(ENRAGE_DEFAULT_START[kind])


# 无封顶等级：maxi(0, floor((turn - start) / 2) + 1)；P3 豁免恒 0。
func enrage_level() -> int:
	if _enrage_p3_exempt():
		return 0
	var start := enrage_start_turn()
	if start <= 0:
		return 0
	var lv: int = int(floor(float(int(turn_count) - start) / 2.0)) + 1
	return maxi(0, lv)


func enrage_step() -> float:
	var r := _enrage_room()
	var kind := String(r.kind) if r != null else ""
	return float(ENRAGE_STEP.get(kind, 0.0))


# 线性递增倍率（1 + lv × step，无上限）；Lv.0 / P3 = 1.0。
func enrage_mult() -> float:
	var lv := enrage_level()
	if lv <= 0:
		return 1.0
	return 1.0 + float(lv) * enrage_step()


# 高叠层递进穿盾比例（只在直接攻击 reason=="attack" 的闸口内部拆分生效）：
# normal/elite：lv<3=0，lv3=25%，lv4=40%，lv≥5=60%（此后每级 +5%，上限 80%）；
# boss：lv<4=0，lv4=25%，lv5=40%，lv≥6=60%（此后每级 +5%，上限 80%）；P3 恒 0。
func enrage_pierce_pct() -> float:
	var lv := enrage_level()
	if lv <= 0:
		return 0.0
	var r := _enrage_room()
	var kind := String(r.kind) if r != null else ""
	if kind == "normal" or kind == "elite":
		if lv < 3:
			return 0.0
		if lv == 3:
			return 0.25
		if lv == 4:
			return 0.40
		return minf(0.80, 0.60 + float(lv - 5) * 0.05)
	if kind == "boss":
		if lv < 4:
			return 0.0
		if lv == 4:
			return 0.25
		if lv == 5:
			return 0.40
		return minf(0.80, 0.60 + float(lv - 6) * 0.05)
	return 0.0

## W1/C2（2026-12-06）：敌方自损唯一出口——自损永远不能把敌人打到 0。
## 口径来自 W0 §6「自损统一钳 1 HP」：所有 gimmick / enemy_system 的自损分支都走这里，
## 禁止各自写 maxi(0,…) 或 maxi(1,…)。不吃护甲、不触发 on_damaged（自损不是玩家造成的伤害），
## 不消耗 RNG；返回真实损失（可能小于请求值）。
func enemy_self_damage(amount: int, tag: String = "反噬") -> int:
	var dmg: int = maxi(0, amount)
	if dmg <= 0:
		return 0
	var before: int = int(enemy_hp)
	# W11b F4 / F0 I-2：先写入「本次伤害后的 HP（可为 0）」，再同步阶段（仅勇者的阴影 opt-in），
	# 最后钳 1——自损同样不能跨阈值直接击杀跳过 P3 终局。
	enemy_hp = maxi(0, before - dmg)
	sync_phase_before_clamp()
	enemy_hp = maxi(1, enemy_hp)
	var lost: int = before - int(enemy_hp)
	if lost > 0:
		if _telemetry != null:
			_telemetry.on_enemy_self_damage(lost)
		hud._log("💥 %s：%s -%d HP（剩余 %d，自损不致死）" % [tag, enemy_name, lost, int(enemy_hp)])
	return lost


## W11b F4（§9.5.7 / F0 0-E）：扣血路径统一收口——先同步 P2/P3 阶段，再执行血锁钳 1。
## 调用时机固定：enemy_hp 已写入「本次伤害后的值（可为 0）」之后、记账与死亡判定之前。
## 钩子只对实现了 sync_phase_before_clamp 的 gimmick 生效（仅勇者的阴影 opt-in，其它敌人 no-op），
## 因此直击/穿透/DoT/核爆/自损共用一个收口点，不会跨阈值先归 0 再锁、也不会跳过终局。
func sync_phase_before_clamp() -> void:
	if current_gimmick != null and current_gimmick.has_method("sync_phase_before_clamp"):
		current_gimmick.sync_phase_before_clamp(self)
	# P3 血锁兜底：钩子可能刚进入 P3，立刻抬到下限（与 apply_enemy_hp_floor 同一下限来源）。
	if current_gimmick != null and current_gimmick.has_method("hp_floor"):
		var floor_v: int = current_gimmick.hp_floor(self)
		if floor_v > 0:
			enemy_hp = maxi(floor_v, enemy_hp)


## P-审计 P1（2026-08-24）：不可击杀锁血统一收口。
## 任何扣血路径（直击/穿透/DoT/元素爆发）结算后调用；由当前 gimmick 声明下限
## （勇者的阴影 P3 = 1，和解为唯一出口），杜绝旁路击杀。无 gimmick 或未声明 = 不干预。
func apply_enemy_hp_floor() -> void:
	if current_gimmick != null and current_gimmick.has_method("hp_floor"):
		var floor_v: int = current_gimmick.hp_floor(self)
		if floor_v > 0:
			enemy_hp = maxi(floor_v, enemy_hp)
	# 2026-11-12 Step 1：阶段触发统一在「任何扣血路径收口之后」检查，避免 DoT/爆发漏检。
	if current_gimmick != null and current_gimmick.has_method("on_hp_changed"):
		current_gimmick.on_hp_changed(self)


# ---------------------------------------------------------------------------
# 2026-11-12 Step 1：玩家侧减益（debuff_system）对外入口
# 怪物/gimmick 只调 apply_debuff；结算层只读 debuffs 的 *_mult() 查询。
# ---------------------------------------------------------------------------
func apply_debuff(id: String, turns: int = -1, stacks: int = 1, extra: Dictionary = {}) -> bool:
	if debuffs == null:
		return false
	return debuffs.apply(self, id, turns, stacks, extra)


# 2026-11-16 DoT 相位：对敌挂层的统一入口。层数立即落地（减攻/牌谱即时结算/HUD 当轮读取不受影响），
# 但若处于结算后相位（turn_resolved=true，转轮符号/牌谱/敌人回合钩子），本回合先记入 pending，
# enemy_system.tick_status() 结算时摘出这些层，下一回合 begin_player_turn 清空 pending 后才开始跳伤害。
# 转轮前施加（道具在行动阶段用，turn_resolved=false）不记 pending，当回合就跳，与玩家 debuff 规则对称。
func add_enemy_status(st: String, layers: int) -> void:
	if layers <= 0 or st == "":
		return
	enemy_status[st] = int(enemy_status.get(st, 0)) + layers
	if _unlock_system != null:
		_unlock_system.record_status_applied(st, layers)
	if turn_resolved:
		enemy_status_pending[st] = int(enemy_status_pending.get(st, 0)) + layers
	if charm_effects != null:
		charm_effects.on_status_applied(st, layers)   # Sprint 1A：挂状态钩子（毒腺囊 +1 / 酸蚀爆裂）


func debuff_summary() -> String:
	return debuffs.summary() if debuffs != null else ""


func notify_armor_break() -> void:
	# 腐蚀随破甲解除；再通知 gimmick 的「首次破甲」触发。
	if debuffs != null:
		debuffs.clear_on_armor_break(self)
	if current_gimmick != null and current_gimmick.has_method("on_armor_break"):
		current_gimmick.on_armor_break(self)
	if _unlock_system != null:
		_unlock_system.record_armor_break()
	if charm_effects != null:
		charm_effects.notify_armor_broken_once()   # Sprint 1A：破甲钩子（单 SPIN 去重）
