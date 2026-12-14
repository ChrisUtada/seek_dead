class_name RoomData
extends Resource

# Phase D 资源化：房间序列的数据载体（原 ROOMS 内联字典数组）。
# 每个房间一个 resources/rooms/*.tres；扫描收集见 duel_controller._ready 的 ResourceScan。
# 字段与原 ROOMS 字典键一一对应，结算逻辑（克制/胜负/净化/房奖励）行为不变。

@export var name: String = ""
@export var hp: int = 0
@export var atk: int = 0
@export var archetype: EnemyArchetype = null  # T5 行为族引用（意图剖面/数值基准；空 = 走按幕分档默认表 + 自身数值）
@export var intents: Array[IntentData] = []  # T20：本房意图加权表（空 = 行为族剖面/按幕分档默认表，见 StatusSystem.ACT_INTENT_WEIGHTS；显式表不受按幕过滤）
# W2（2026-12-06）：固定短循环——非空时第 N 回合取 cycle[(N-1) % size]，不消耗 RNG；空 = 走加权回退。
@export var intent_cycle: Array[String] = []
# W2：连续非攻击上限——普通/精英默认 2，干扰型 BOSS 房显式 1，0 = 不约束。
@export var max_non_attack_streak: int = 2
# W5（2026-12-06）：软狂暴起算回合。0 = 按 kind 取默认（normal 7 / elite 9）；Boss 恒不套用。
# >0 显式覆盖（仍只对 normal/elite 生效）。
@export var enrage_start_turn: int = 0
# W12 用：职责分类（本单只落字段，不消费）
@export_enum("none", "base", "build", "operation", "output") var duty: String = "none"
@export var mechanic_beats: Array[String] = []   # 只读说明（HUD/断言），本单不消费
@export var counter_tags: Array[String] = []     # W6–W11 填，本单只落字段
# 阶段 1（2026-12-14）：复合干扰拍——列出的干扰意图在本拍追加 0.5× 基础攻击。
# 只允许非直接意图；伤害仍走 enemy_deal_damage 唯一闸口，不新增意图条目、不消耗 RNG。
@export var compound_intents: Array[String] = []
# 阶段 2（2026-12-14）：double 意图单段倍率。默认 0.6（两段合计 1.2×ATK）；
# 只允许非 BOSS 普通房显式覆盖，保留 ACT1/ACT3 既有双段口径。
@export var double_hit_mult: float = 0.6
@export var armor: int = 0          # 护甲（扁平池）：伤害先破甲后掉血；0 = 无护甲（RPG 式破甲机制）
# 检查器下拉：@export_enum 需字面量（Godot 限制），词汇与 ElementCounter.ELEMENT_ENUM 同步，
# 漂移由 duel_controller._ready 的 is_valid_element 启动校验兜底。
@export_enum("none", "fire:火", "ice:冰", "poison:毒", "light:光", "dark:暗") var element: String = "none"  # 元素（弱/抗由 ElementCounter 推导，不存冗余字段）
# W14-E1（2026-12-09）：攻击元素——独立于上方 element（敌人弱抗），首版只供 attack/heavy/double。
# 默认 none；按意图类型的显式覆盖用 attack_element_by_type 字典（键 = attack/heavy/double）。
@export_enum("none", "fire:火", "ice:冰", "poison:毒", "light:光", "dark:暗") var attack_element: String = "none"
@export var attack_element_by_type: Dictionary = {}
@export_enum("normal", "elite", "chest", "event", "camp", "boss") var kind: String = "normal"    # 房间类型（chest/event=宝箱/事件非战斗房，camp=Boss 前营地；M-02a）
@export var gimmick_script: Script      # BOSS 专属机制脚本（extends BossGimmick）；非 BOSS 房留空。_start_room 实例化并赋值 current_gimmick
@export var gimmick_params: Dictionary = {}  # T24：gimmick 参数字典（如 rust_armor 的 interval/per_stack/max_stacks）；空 = gimmick 默认值
@export var act: int = 1                # 幕号（1/2/3）；_build_run 按幕分组抽房（每幕 5 normal + 2 elite + 1 常规 boss）
# 2026-12-13 节点难度：该房对应的幕内节点号（1..9）；-1 = 非节点模式/未标注。
# 非导出：仅运行时由 run_nodes 标注，不写进 .tres。
var node_index: int = -1
@export_enum("fixed", "rotating", "hidden") var boss_role: String = "fixed"  # T25：常规 BOSS 候选角色——fixed 固定首领（默认高权重）/ rotating 轮替 / hidden 隐秘（幕内全清后开启）
@export var final_boss: bool = false     # T25：真·最终——独立于候选池，通关 Act3 后追加为整局最后一间（勇者的阴影）
@export var boss_reward_weapons: Array[String] = []   # BOSS 战利品·主题武器池（武器 .tres 路径）；空则按 element 从 WEAPON_POOL 取未持有者
@export var boss_relic_path: String = ""              # BOSS 战利品·专属信物（ItemData passive .tres 路径），占护符槽 1/3；空则不掉信物
@export var art: Texture2D = null                     # 专属立绘（BOSS 用）：入场时替换默认 enemy.png 并演出退场/入场；空 = 默认敌人图
@export var art_scale: float = 1.0                    # 立绘显示倍率（基准 48×48；1.0 = 同规格，2.0 = 96×96）——只用整数倍
# 纯展示用机制摘要（C4-3）：右栏最多 3 行短句，空 = 不占位。
# 只影响显示，不参与任何机制结算；数值必须与 gimmick_params 保持一致（由截图采集日志交叉核对）。
@export var mechanic_summary: String = ""
