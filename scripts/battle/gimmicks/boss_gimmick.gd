class_name BossGimmick
extends Resource

# S10 T2：BOSS 专属机制基类。
# 每个 BOSS 一个子类，覆写下列钩子；duel_controller 在 BOSS 房 _start_room 时
# 实例化对应脚本（RoomData.gimmick_script）并赋值 current_gimmick，
# 非 BOSS 房 current_gimmick = null，所有钩子调用处均已显式判空跳过。
# 钩子参数 ctrl = DuelController 实例（动态访问其字段/方法，故参数不标类型以保持动态访问）。

# 进入 BOSS 房时调用一次（清状态、打开场日志）
func on_room_start(ctrl) -> void:
	pass

# 每个玩家回合开始时调用（推栈/锁轮/注废铁等逐回合效果）
func on_turn_begin(ctrl) -> void:
	pass

# 敌人受到玩家伤害后调用（dmg = 本次结算造成的总伤害）
func on_damaged(ctrl, dmg: int) -> void:
	pass

# W11b F3：投影实例复用（勇者的阴影）——每次应用前由 shadow_projection 调用，
# 把实例内部节拍预热到「本次必触发」的位置；真实房间不调用（行为不变）。
func prime_for_projection(ctrl) -> void:
	pass

# W11b F3：投影生效拍内玩家对敌人造成伤害时转发（仅投影路径，不复制房级阶段钩子）。
func on_projection_damaged(ctrl, dmg: int) -> void:
	pass

# W11b F3：投影生效拍结束（回合收口）时转发，用于清理只应持续本拍的投影状态。
func on_projection_end(ctrl) -> void:
	pass

# 玩家转轮结算完成后调用（天平审判官 compulsion_rule 规则判定用：空转/MISS 回合也触发，
# 时机 = combat.evaluate 攻击结算后、敌人行动前；gimmick 可读 ctrl.grid 停轮结果）
func on_turn_resolved(ctrl) -> void:
	pass

# 玩家停轮后、结算前调用（深渊监视者 abyss_erosion P2 闪回暴走）：返回 true 则本次停轮作废、强制免费重转
# （gimmick 自行掷概率并消费标志；每回合仅一次，重转结果照常结算）
func consume_flashback() -> bool:
	return false

# 玩家使用消耗品后调用（effect = 消耗品 effect 字段；item_id = 实际消耗的物品 id；
# 勇者的阴影 P3 和解检测用 heal_potion / purify_potion；显式判空）
func on_consumable_used(ctrl, effect: String, item_id: String = "") -> void:
	pass

# 玩家打出 special 三连时调用（rust_armor 等据此清层数）
func on_special_triple(ctrl) -> void:
	pass

# 本回合是否属于机制释放后的恢复/输出窗口；供回合目标提示查询，不改变结算。
func recovery_window(_ctrl) -> bool:
	return false

# Step 5：恢复窗口的标题与说明。标准提示按机制取真实文案，避免所有 BOSS 都显示「熔铸间隙」。
# 只影响提示，不参与结算；返回空串 = 用通用文案。
func recovery_title(_ctrl) -> String:
	return "间隙"

func recovery_detail(_ctrl) -> String:
	return "本回合敌人不追加新的加压或干扰；可治疗、净化、破甲或集中输出。"

# Step 5：本回合所处的节奏窗口名（蓄势 / 爆发 / 恢复）；空串 = 该机制不声明窗口。
# 纯读状态，供 HUD 标签与标准提示展示，不参与结算。
func rhythm_window(_ctrl) -> String:
	return ""

# P-审计 P1（2026-08-24）：敌人 HP 任意路径变动后的「不可击杀」下限声明钩子。
# 返回 >0 的值则 controller 统一收口 enemy_hp = max(下限, hp)；默认 -1 = 无下限。
# 用例：勇者的阴影 P3 血锁（和解为唯一出口）——直击/穿透/DoT/元素爆发全部覆盖，杜绝旁路击杀。
func hp_floor(ctrl) -> int:
	return -1


# W11b F4（2026-12-08）/ F0 I-2：扣血路径「先同步阶段、再钳 1」的可选前置钩子。
# 调用时机由 duel_controller 统一：enemy_hp 已写入「本次伤害后的值（可为 0）」之后、
# 记账与死亡判定之前（直击/穿透/DoT/核爆/自损同一收口点）。
# 默认空实现 = 不改变其它敌人的阶段语义；仅勇者的阴影 opt-in（内部 _sync_phase_by_hp）。
func sync_phase_before_clamp(ctrl) -> void:
	pass


# W11b F4（2026-12-08）/ F0 0-D：P3 终局失败无效域的 opt-in 声明。
# 默认 false = 不启用；勇者的阴影在 P3 返回 true，combat_system.evaluate() 据此在
# 「未达成和解条件」时跳过本次 SPIN 的全部新收益（既有 DoT/护盾/房间状态/护符照常）。
func p3_finale_active(ctrl = null) -> bool:
	return false


# W11b F5（2026-12-08）：战斗内常驻状态的可选只读快照（HUD 唯一读取口）。
# 默认空 = 不显示额外状态；勇者的阴影返回投影组/下一拍/镜像/P3 进度。
# 纯读：不得写字段、不得消耗 RNG、不得触发结算。
func status_snapshot(ctrl) -> Dictionary:
	return {}


# 2026-11-12 Step 1：玩家破甲（护甲清零）后调用——共用触发模块的「首次破甲」触发点。
func on_armor_break(ctrl) -> void:
	pass


# 2026-11-12 Step 1：敌人 HP 任意变动（含 DoT / 核爆 / 锁血收口）后调用——「阶段转换」触发点。
func on_hp_changed(ctrl) -> void:
	pass
