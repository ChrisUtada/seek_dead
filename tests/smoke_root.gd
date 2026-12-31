extends Node

# ============================================================================
# P1-A 冒烟基建 · L2 全流程驱动 + L3 BOSS 相位探针（场景入口，正常游戏启动路径）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/smoke_root.tscn
# （必须以「运行场景」而非 --script 启动：--script 模式不注册 SaveSystem autoload，
#   meta_store.gd 编译即失败；本场景方式下 autoload 完整、controller 依赖链可编译。）
#
# L2 固定种子三局：
#   Run A「生存局」（完全原生数值）——朴素策略的自然天花板基线；终局分支合法即可。
#   Run B「通关局」（神装 HP + 伤害 ×40）——必须打穿 24+1 房至元进度三选一（流程正确性）。
#   Run C「公平通关局」（仅神装 HP，伤害原生）——证明真实战斗链路能清空全部房型与常规 BOSS；
#       真·最终 P3 血锁走和解通道（阶段 6：放下武器 + 有效三连 / 任意治疗符号 /
#       heal_potion·purify_potion 实际消耗任一即和解；末房预算统一为常规值；见 _room_budget）。
# L3 十三个 gimmick 定向探针——压血跨相位阈值调 on_damaged，断言 _phase* 置位/保持 + 全钩子无崩溃。
#
# 断言三类：① 状态不变式（仅在 PLAYING 回合严格判定；WON/LOST 过渡回合允许击杀溢出负血）
# ② gimmick 相位单调翻转 ③ 经济收支非负与清房入账。汇总行前缀 SMOKE|。
# ============================================================================

# 2026-12-08 W13（换机后重跑）：旧机 300s 可跑完 Run D 的 483 回合；本机同轨迹需更长墙钟，
# 300s 会在末房 P3 中途触发 DEADLINE（24 房已胜、轨迹未漂移）。放宽到 1800s 只改墙钟容差，
# 不改回合常量、不改断言。（W16 重定后 Run D 为 307 回合，见下方常量。）
const DEADLINE_MS := 1800000
const TURN_BUDGET_NORMAL := 400
const TURN_BUDGET_ASSIST := 150
const GOD_HP := 1000000
# W12/R7（2026-12-08）：第二端到端驱动——会通关的 bot 固定种子打穿流程。
# 断言「到达 ACT3 常规 BOSS（房 24）」+ 房数/回合常量；漂移即红，防止覆盖静默缩水。
const RUN_D_SEED := 404
const RUN_D_MIN_MAX_ROOM := 24
const RUN_D_EXPECT_ROOMS_TOTAL := 25
# Run D 覆盖最终 BOSS P3；P3 段回合数已由 bot 策略收敛，改动怪物血量后需整段重测。
const RUN_D_EXPECT_TOTAL_TURNS := 218   # Sprint 4 Stage 9C 血攻校准后重钉（两次独立 legacy 串行进程均为 218；旧 206）
# 节点模式（2026-12-27 十节点单带转轮）：三幕 × 10 节点 + 真·最终 = 31 房（每次 10 节点中 4 普通+2 精英+1 Boss+2 特殊+1 营地）。
# 固定 7 战/幕（4 普通 + 2 精英 + 1 Boss）；回合数按节点路线实跑两次独立读数钉死。
const RUN_D_EXPECT_ROOMS_NODE := 31
# 2026-12-12 P3 三连 bot：Run D 覆盖最终 BOSS P3；P3 段回合数已由 bot 策略收敛，
# 改动怪物血量后需整段重测。
# 2026-12-12 九节点骨架：每幕固定 4 普通 + 2 精英 + 1 Boss（7 战），
# Run D 整局缩短；实测（seed=404，rooms=28 / max_room=28）total_turns=188。
# max_room = 驱动实际进入并采样的最大 1-based 房号（room_index+1）；终局 Boss 是房 28。
# 2026-12-12 Stage 2 奖励方向：节点 2/3/6 的战后 Draft 按 reward_tag ×2.5，
# 固定种子 bot 的构筑轨迹改变；重测（seed=404，rooms=28）total_turns=219。
# 2026-12-13 难度中档爬坡：ria 按幕×节点抬高，同种子整局多 1 回合到 215。
const RUN_D_EXPECT_TOTAL_TURNS_NODE := 262   # Sprint 6B 后重钉（去除图标粒子全局随机流干扰，两次全新 node 串行进程均为 262；旧 261）
# 节点模式终局预算：路线变化后终局「有效三连」的随机尾更长（实测 400 回合未命中）。
# 这是防挂死上限，不是通关判据；三连本身仍由 shadow_projection 的 TripleRule 判定。
const TURN_BUDGET_NODE_FINAL := 1200
# BOSS HP 相位免检清单（唯一豁免来源；清单与设计说明见 tests/boss_phase_exempt.gd）。
const BossPhaseExempt := preload("res://tests/boss_phase_exempt.gd")
const TripleRuleRef := preload("res://scripts/battle/triple_rule.gd")
const RUN_SAVE := preload("res://scripts/systems/run_save.gd")
const RUN_NODES := preload("res://scripts/systems/run_nodes.gd")
# 真·最终 BOSS P3 有效三连策略开关（反证用：置 false 即回到旧的「逐帧停列」）。
const P3_TRIPLE_BOT := true
# 特殊房（宝箱/事件）与 Draft 内容都由 DuelController.forced_run_seed 在每局重置时派生：
#   特殊房 special_rng.seed = shop_run_seed ^ 0x5A17（RunSetup）
#   Draft    _rng.seed        = DraftComposer.derive_run_seed(shop_run_seed)
# 2026-12-04 起测试驱动只设 forced_run_seed，不再在夹具里重钉 shop_run_seed / Draft RNG
# 或重建特殊房；派生规则只存在于产品代码。
#
# bot 选卡规则（体验单 2026-12-10 C 组）：按内容，不按下标。
#   排序键 = 增长 id > 奖励 id > 路径 > 标题（room_flow.bot_option_key），取字典序最小的一张；
#   成长位优先（prefer 含 growth）时只在该子集里比。C4 反证：同一组卡打乱顺序，选择不变。
#   规则改动会改变固定种子局的构筑与回合轨迹，基线（EXPECTED_CHECKS / Run D 回合）需重新钉。
# 覆盖收敛：固定 forced_run_seed 后，参与判定的 checks 与合法跳过数必须每次一致。
# 修改任何会影响逐回合断言上限的逻辑时，必须同步更新这两个常量（这是闸门，不是报告值）。
# 2026-12-03：稀有度互换（plague_reaper→rare / glacier_greatsword→common）改变 Draft 抽取与
# 解锁序列，空档案下的 checks 3385→3476。2026-12-04：run_seed 入口把特殊房/Draft 派生收到
# 产品代码，测试只设 forced_run_seed；数值按本轮实跑重钉。闸门内 APPDATA 隔离且每轮清空，
# 所以该值是「空档案 + 固定种子」的常量，与玩家档案无关；单独跑本场景（不隔离档案）会因
# 档案里的回路（CircuitSystem.restore_for_run → Draft 的 owned 过滤）不同而漂移（实测 3021；
# 清空 circuit_inventory 后回到 3476），不是同一口径，不能用它更新本常量。
#
# 2026-12-06 W1-R1：按 W0 §11 重定基线一次（3476→3049）。这不是用重定掩盖覆盖下降
# （没有删套件、跳过数仍为 14），而是设计内行为改变导致分支改道后的确定性读数：
#   ① C9 注废/锁轮列号改为「宣告时确定」（status_system.declared_reel），干扰落到与旧随机的不同列，
#      后续指令分支改道，走到不同的断言数量；执行期 randi() 已按 §10 保流（enemy_system._do_jam/
#      _do_lock 无条件抽样后丢弃），这两处抽样与旧版逐位一致（loot_ui 由 FAIL 回 PASS 即此证据）。
#   ② C3 boss_atk_mult>1.0 时意图强制转为直接攻击，多出攻击结算、少一次干扰分支。
#   ③ C6 阶段切换不再重抽意图：删掉的 randf 是被修复 bug 的随机消耗，登记为【随机流变更点】，
#      阶段切换之后的序列与旧版不同，属允许变化，不补 dummy 抽样。
#   ④ C7 阶段推进改由 on_hp_changed 驱动，DoT 可更早进入下一阶段 / P3 提前结束。
# 重定证据：同一构建连跑两次 --full 均为 checks=3049（total_checks=3051 / fails=0 / skipped=14），
# 其余同种子套件（i7_full_flow / pattern_sample / t3m0_turn_timing / t3b_combination / loot_ui）全部保持绿。
#
# 2026-12-06 W2：按 W0 §11 重定基线一次（3049→3056；本单获授权的唯一一次）。变化来自设计内行为：
#   ① ACT1 12 只普通怪配置 intent_cycle，宣告期不再调用 roll_intent 的 randf（W2 §2.1 明令「循环路径不消耗 RNG」），
#      登记为【随机流变更点】；战斗轨迹改道（房数 54→55、回合 524→535），条件性断言的实例数随之变化。
#   ② 覆写白名单按触发源收口到「调度器自有意图」（cycle 房）；回退房的相位剖面改写（律法宣告 rule、
#      split_ego/shadow_projection 的 P2/P3 意图表）保持原样，律法达成/恢复拍等分支恢复覆盖。
#   ③ 连续非攻击约束在覆写之后生效，ACT2+/Boss 偶发强制攻击（本次取证：终焉守望×2、湮灭领主×1），改道后续分支。
# 重定证据：同一工作树连跑两次 --full 均为 checks=3056（total_checks=3058 / fails=1 / skipped=14；
# 唯一 fails 就是本条常量断言本身），两次 step-4 轨迹一致（rooms=55 / turns=535 / forced=3）；
# 检查类别集合未变（归一化后 176 类不变），只是同类实例数净 +7。
# 2026-12-06 W3：按 W0 §11 重定基线一次（3056→3336；本单获授权的唯一一次）。变化来自设计内行为：
#   ① 锁轮组合无效（W3 §3.3）：锁轮列不进 counts，只走「1 格基础通道」，三连/共鸣/克制核爆/回路/牌谱分支改道，
#      原本「锁轮列参与组合」的整段结算消失，后续条件性断言实例数随之变化。
#   ② 夺轮改单列第 2 跳（W3 §3.5）：旧 auto_stop 逐列停轮的分支被单列 forced 取代，玩家可控列从 0 变 2，
#      转轮/停轮相关的覆盖分布改变。
#   ③ 乱权改原地污染真实带（W3 §3.4）：旧实现只置 pending 标志、唯一消费点在 rebuild，实际零效果；
#      现在 SPIN 时真实注入废铁格，落点与后续判定改道。
# 随机流：_do_steal 照旧无条件 randi()%REELS 保流（结果仅在缺列时兜底）；scramble/lock/jam 不新增抽样。
# 重定证据：同一工作树连跑两次 --full 均为 checks=3336（total_checks=3338 / fails=1 / skipped=14；
# 唯一 fails 就是本条常量断言本身，LOGCHECK 的 1 条 BAD 也同源），两次 step-4 读数逐字节一致。
#
# 2026-12-06 W6：按 W6 工单 §7 重定基线一次（3336→3420）。变化来自设计内行为：
#   ① ACT1 12 只普通怪改为 intent_cycle 确定性循环 + trait 重写（W6 §2），入场/边界的意图与行动改写点改道，
#      条件性断言实例数随之变化（循环拍数、破甲窗口、毒液拍等）。
#   ② double（R1）登记为正式意图并接入调度/执行，凡 cycle 含 double 或 gimmick 改写为 double 的拍，
#      结算路径从「attack + extra」改为两条 enemy_deal_damage，后续断言的命中分布改变。
#   ③ 余烬失衡（enemy_vulnerable_turns）与寒鳞霜层反击插入玩家伤害闸口，部分伤害值/回合分支改道。
# 重定证据：同一工作树连跑两次（隔离 APPDATA，固定 forced_run_seed）均为 checks=3420
# （total_checks=3422 / fails=1 / skipped=14；唯一 fails 就是本条常量断言本身）。
#
# 2026-12-07 W7：按 W7 工单 §6 / W0 §11 重定基线一次（3420→3266）。变化来自设计内行为：
#   ① ACT2 12 只普通怪改为 intent_cycle 确定性循环（暮色/炎锋/迷魂纯循环，其余 9 只机制周期化）；
#      循环拍替代加权回退，每回合少一次 randf()，战斗轨迹与回合数改道（ACT2 战斗普遍更短）。
#   ② 圣壳/石壳补起始护甲（修 C1），破甲钩子首次真实触发；石壳破壳当拍改重击并补甲。
#   ③ 铁胃/夺盾/献祭/回声等机制从一次性改为周期，条件性断言实例数随之下降。
# W7 重定证据：同一工作树连跑两次 --full 均为 checks=3266
# （total_checks=3268 / fails=1 / skipped=14；唯一 fails 就是本条常量断言本身；DEV 0），
# 两次 step-4 读数逐字节一致。
# W8 重定证据：ACT3 12 只普通怪改为 intent_cycle + 周期 trait（黑曜护甲/坍缩易伤/裂界同调等），
# 同一工作树连跑两次 smoke_root 均为 checks=3203（total_checks=3205 / fails=1 / skipped=14；
# 唯一 fails 就是本条常量断言本身）。
# W9 重定证据：12 只精英改为 w9_elite_gimmick + intent_cycle（叠甲/咏唱/献祭/发牌等周期机制），
# 同一工作树连跑两次 smoke_root 均为 checks=3429（total_checks=3431 / fails=1 / skipped=14；
# 唯一 fails 就是本条常量断言本身）。
# W10 重定证据（2026-12-07）：9 个 ACT1+ACT2 BOSS 循环化后，循环房不再消耗全局随机流
# （旧路径 _roll_intent 每条意图抽一次），整局房间序列/回合数随流漂移；同一工作树连跑两次
# 均为 checks=2717（total_checks=2719 / fails=0 / skipped=13）。Run A（朴素策略，seed 101）
# 第 8 房冰封铁瓮 LOST——终局分支合法（套件下限 ≥3 房），覆盖差异来自流漂移而非断言丢失。
# W11a 重定证据（2026-12-07）：ACT3 三只 BOSS 改为确定性 intent_cycle + P2/P3 新机制后，
# Run B/C 的战斗轨迹与条件性断言实例数改道（2717→2647，-70）；断言类别未删，只是同类实例
# 随回合数变化。同一工作树连跑两次 --core 均为 checks=2647（total_checks=2649 / skipped=13，
# 唯一 fails 就是本条常量断言本身）。Run A 仍止步 ACT1 BOSS 房 8（见 _run_a_survival 注释）。
# W11b F3 读数（2026-12-08）：投影按次预热（F3-1）、P2 镜像专用 RNG（F3-2）、
# 不兼容项移出本轮袋（F3-3）上线后，最终 Boss 的投影真正兑现机制（锁轮/律法/剥符/注废等），
# 全流程两次独立读数一致（checks=2759 / total_checks=2761 / fails=0 / skipped=13），
# 相对 F1 的 2766 净 -7。该值是过程读数，已被 F4/F6 读数取代。
# W11b F4 读数（2026-12-08）：P3 终局改为「仅有效三连」唯一出口（单个治疗符号 /
# 恢复净化消耗品不再通关）+ P3 确定性意图后，本 THE 读数：末房勇者的阴影分别 31t / 27t
# peaceful 收束（均走到 WON_GAME、房 25）；同一工作树两次独立进程读数一致
# （checks=2570 / total_checks=2572 / fails=0 / skipped=13，相差 2759→2570 全部是逐拍
# 不变量与条件性断言的实例数随回合轨迹改道，断言类别未删、skipped 清单同为 13）。
# W11b F6 正式基线（2026-12-08）：F6 收口时同一工作树再用两次独立进程复跑，读数一致
# （checks=2570 / total_checks=2572 / fails=0 / skipped=13）；checks 与 total_checks 相差的
# 2 条即本文件末尾的两条 meta 断言（覆盖收敛 + 合法跳过）自身。skipped=13 与
# boss_phase_exempt.gd 的 9 BOSS / 13 字段一致。至此 2570 为**正式基线**（本单唯一一次重定）。
# W12 阶段一重定（2026-12-08）：房位职责固定抽怪（去全局 shuffle，RunSetup）改变了全部
# 固定种子局的房序列与回合轨迹；同时新增 Run D（第二端到端驱动，会通关的 bot，seed=404）
# 把覆盖钉死到 ACT3 常规 BOSS。断言类别未删，checks 随轨迹实例数 + Run D 上升。
# 重定证据：同一工作树两次独立进程均为 checks=5379（total_checks=5381 / fails=0 / skipped=13），
# Run D 读数固定 rooms=25 / max_room=25 / total_turns=305。
# W16 重定（2026-12-09）：B2 五只数值离群怪 HP 上调 + A2 开场压力 ATK 下调改变固定种子局的
# 战斗轨迹与回合数（Run D 末房三连等待 191→70 回合等），断言类别未删、skipped 仍 13。
# 同单一并修正 Run B 的末房预算：P3 唯一出口「有效三连」是随机尾（基线实测 Run C 58 /
# Run D 191 回合），assist 的 150 回合预算在 W16 改道后假红（seed=202 末房 151 回合未成三连）；
# 末房对所有驱动改走常规 400 回合预算（见 _room_budget），常规房防卡死阈值不变。
# 重定证据：同一工作树两次独立进程（隔离 APPDATA）均为 checks=6401
# （total_checks=6403 / fails=2 / skipped=13；两个 fails 就是 Run D 回合常量 + 本条常量自身，
# 常量订正后为 fails=0）；Run D 读数固定 rooms=25 / max_room=25 / total_turns=307。
# W17 重定（2026-12-09）：真人复验主观「合适」并给出「稍作增强」→ player_hp_base 100→110（+10%）。
# 玩家池变大改变固定种子局的生存回合轨迹与逐拍断言实例数；断言类别未删、skipped 仍 13，
# Run D 回合数不变（307）。重定证据：同一工作树两次独立进程（隔离 APPDATA）均为 checks=6415
# （total_checks=6417 / fails=0 / skipped=13）；Run D 读数固定 rooms=25 / max_room=25 / total_turns=307。
# 2026-12-10（体验单第 4 单 C 组）：bot 选卡从「按下标取第一张」改为「按内容键取字典序最小」，
# 这是工单明确允许的「换了个人玩」：固定种子局的构筑与轨迹改道，收益是选卡与候选顺序解耦。
# 同时新增 2 条 C4 反证（内容规则选卡 / 打乱卡序不改选择），断言类别未删、skipped 仍 13。
# 重定证据：同一工作树两次独立进程（隔离 APPDATA）均为 checks=5192（total_checks=5194 /
# fails=0 / skipped=13）；Run D 读数固定 rooms=25 / max_room=25 / total_turns=277。
# 2026-12-12 W12 目标带重定（3 只房 HP 下调：重锤蛮兵 0→120 / 寒铁精英 113→102 /
# 圣盾守关 155→140）第四次改道：两次独立进程（APPDATA 分别为 smoke_legacy_a/b）均为
# checks=4667 / total_checks=4669 / fails=2（就是本条与 Run D 回合常量本身）/ skipped=13；
# Run D 固定 rooms=25 / max_room=25 / total_turns=290。
# 中途试过重锤蛮兵 hp=112（−20.0%）：Run D 在真·最终 BOSS P3 血锁前和解失败，卡到 400 回合
# 预算（STUCK，checks 冲到 6768）。按「20% 是护栏、不为凑数破整局」改取 120（−14.3%），
# Run D 恢复通关；这个 STUCK 是 bot 构筑轨迹差异（P3 无和解手段），不是数值死锁。
# 2026-12-12 P3 三连 bot（第五次改道）：bot 在真·最终 BOSS P3 主动凑有效三连；
# 两次独立进程（APPDATA 分别为 _tmp_run_leg1/2）均为 checks=3918 / total_checks=3920 /
# fails=2（同上）/ skipped=13；Run D 固定 rooms=25 / max_room=25 / total_turns=204。
# 本条覆盖最终 BOSS P3；P3 段回合数已由 bot 策略收敛，改动怪物血量后需整段重测。
# 2026-12-12 跨局耦合收口（第六次改道）：四局改为每局前清大厅存档 + 重建 duel
# （_fresh_run_duel），消除「B 局解锁的 meta 改变 C/D 构筑」的夹具耦合；
# 两次独立进程（APPDATA 分别为 smoke_iso_leg_1/2）均为 checks=3738 / total_checks=3740 /
# fails=2（就是本条与 Run D 回合常量本身）/ skipped=13；Run D 固定 rooms=25 / total_turns=194。
# 2026-12-12 §13 后复测（APPDATA 分别为 s13_leg_1/2）：仍为 checks=3738 / total_turns=194
# （§13 只改节点模式候选；线性旧口径与生产 BUILD 配置未动）。
# 2026-12-13 遗物单槽（第七次改道）：本局 BOSS 遗物最多 1 件，自动化整跑按「保留当前」
# 收口；固定种子 bot 失去第二件起的叠加增益，Run D 战斗变长。两次独立进程
# （日志 .tmp_leg_quick_relic1/2）均为 checks=4074 / total_checks=4076 /
# fails=2（就是本条与 Run D 回合常量本身）/ skipped=13；Run D 固定 rooms=25 / total_turns=207。
# 2026-12-14 阶段 1 ACT1 重做（第十三次改道）：12 普通 + 4 精英 HP/机制改变固定种子 bot
# 的战斗轨迹；两次独立进程（APPDATA 分别为 .tmp_appdata_sr2_legacy1/2）均为
# checks=4212 / total_checks=4214 / fails=2（就是本条与 Run D 回合常量本身）/
# skipped=13；Run D 固定 rooms=25 / total_turns=245。
# 2026-12-14 阶段 2 ACT2 普通重做（第十四次改道）：12 只 ACT2 普通 HP/机制改变固定种子 bot
# 的战斗轨迹；首次读数 checks=4121 / total_checks=4123 / fails=2（就是本条与 Run D 回合常量本身）/
# skipped=13；Run D 固定 rooms=25 / total_turns=227；重钉后两次独立 quick 的 smoke_root
# 复核均为 checks=4121 / fails=0 / total_turns=227，最终 quick 与 full 121 全绿。
# 2026-12-15 复核 A（第十五次改道）：毒雾/暗行/亵渎 HP 回退方案值（120/120/155）改变固定种子
# bot 的战斗轨迹；首次 legacy quick 实测 checks=4212 / total_checks=4214 / fails=2
# （就是本条与 Run D 回合常量本身）/ skipped=13；Run D 固定 rooms=25 / total_turns=237。
# 2026-12-15 阶段 3 ACT3 普通重做（第十六次改道）：12 只 ACT3 普通 HP/ATK/甲/机制参数改变固定
# 种子 bot 的战斗轨迹；首次 legacy quick 实测 checks=4240 / total_checks=4242 / fails=2
# （就是本条与 Run D 回合常量本身）/ skipped=13；Run D 固定 rooms=25 / total_turns=230。
# 2026-12-17 阶段 4 ACT2/ACT3 精英 8 只重做（第十七次改道）：8 只精英 HP/ATK/甲/机制参数改变固定
# 种子 bot 的战斗轨迹；首次 legacy quick 实测 checks=4016 / total_checks=4018 / fails=2
# （就是本条与 Run D 回合常量本身）/ skipped=13；Run D 固定 rooms=25 / total_turns=222。
# 2026-12-18 阶段 5 ACT1/ACT2/ACT3 常规 BOSS 12 只重做（第十八次改道）：12 只常规 BOSS
# HP/ATK/甲/机制参数改变固定种子 bot 的战斗轨迹；首次 legacy 独立 smoke_root 实测
# checks=4128 / total_checks=4130 / fails=2（就是本条与 Run D 回合常量本身）/ skipped=13；
# Run D 固定 rooms=25 / total_turns=225。
# 2026-12-20 阶段 6 最终 BOSS 勇者的阴影重做（第十九次改道）：HP 515→535、P1/P2 出击伤害
# 系数 0.21、P3 放下武器与三路和解改变固定种子 bot 轨迹；首次 legacy 独立 smoke_root 实测
# checks=4261 / total_checks=4263 / fails=2（就是本条与 Run D 回合常量本身）/ skipped=13；
# Run D 固定 rooms=25 / total_turns=245（末房 peaceful 和解，旧 225）。
# 2026-12-22 阶段 9A 美术/图标/符号改名收口验证（非战斗改动）：当前 HEAD f4e9955d 独立
# legacy smoke_root 实测 checks=4219 / total_checks=4221 / fails=1（唯一 fails 就是本条 stale
# 常量）；Run D rooms=25 / total_turns=245 不变。旧 89f95c44 隔离 worktree 同口径复测同为
# 4219 且 PASS/SKIP/ROOM 轨迹逐行一致（9A 提交不改战斗轨迹）；重钉为 4219。
# 2026-12-23 阶段 9B B 目标平衡调值（12 只怪物侧参数）改变固定种子 bot 轨迹：
#   重定前先红：legacy smoke_root 实测 checks=3869 / total_checks=3871 / fails=2（本条 stale 常量 +
#   Run D 回合实测 208）；node 实测 checks=5927 / total_checks=5929 / fails=2（本条 + Run D 回合
#   实测 280）；skipped=13 不变。重钉为 legacy 3869 / Run D 208、node 5927 / Run D 280 后，
#   各两次独立进程（隔离 APPDATA）读数一致且 fails=0（Run D rooms=25 / 208、rooms=28 / 280）。
const EXPECTED_CHECKS := 4305   # Sprint 6B 后重钉（摇奖展示去除 CPUParticles2D 全局随机污染，两次全新 legacy 串行进程均为 4305，skipped=13；旧 4277）
# 重定证据（2026-12-11 收口）：同一工作树两次独立进程（各自隔离 APPDATA）均为
# checks=11406 / total_checks=11408 / fails=0 / skipped=13；Run D 固定
# rooms=31 / max_room=31 / total_turns=612。
# 注意：这是「Run D 回合常量已钉死」之后的数；此前为测量态（常量 0 只打印不判定）时少 1 条。
# 2026-12-11 A 组（节点 1 固定普通战 / 精英节点 2 起 / 节点 2–3 必含普通战）再次改道：
# 两次独立进程（APPDATA 分别为 sd_a_appdata 首启与 sd_fresh1）均为 checks=11441 /
# total_checks=11443 / fails=2（就是本条与 Run D 回合常量本身）/ skipped=13；
# Run D 固定 rooms=31 / max_room=31 / total_turns=716。
# 2026-12-11 B 组（ria 改固定强度档：普通 2 / 精英 4 / Boss 5 / 最终 6）第三次改道：
# 两次独立进程（APPDATA 分别为 sd_b_pin1 / sd_b_pin2）均为 checks=13961 /
# total_checks=13963 / fails=2（同上，回合常量+本条自身）/ skipped=13；
# Run D 固定 rooms=31 / max_room=31 / total_turns=481。
# 2026-12-12 W12 目标带重定第四次改道：两次独立进程（APPDATA 分别为 smoke_rel_1 / smoke_rel_2）
# 均为 checks=13863 / total_checks=13865 / fails=2（同上）/ skipped=13；
# Run D 固定 rooms=31 / max_room=31 / total_turns=728。
# 2026-12-12 P3 三连 bot（第五次改道）：bot 在真·最终 BOSS P3 主动凑有效三连，
# P3 段 584→2 回合；两次独立进程（APPDATA 分别为 _tmp_run_node1/2）均为
# checks=3853 / total_checks=3855 / fails=2（同上）/ skipped=13；
# Run D 固定 rooms=31 / max_room=31 / total_turns=151。
# 2026-12-12 跨局耦合收口（第六次改道）：每局前清大厅存档并重建 duel，四局互不依赖；
# 两次独立进程（APPDATA 分别为 smoke_iso_node_1/2）均为 checks=3820 / total_checks=3822 /
# fails=2（同上）/ skipped=13；Run D 固定 rooms=31 / max_room=31 / total_turns=166。
# 2026-12-12 九节点骨架（第八次改道）：每幕固定 9 节点 / 7 战，Run D 缩短；
# 覆盖收敛读数 checks=4303 / total_checks=4305 / skipped=13，Run D
# rooms=28 / max_room=26 / total_turns=188（两次独立进程一致后钉死）。
# 2026-12-12 Stage 2 奖励方向（第九次改道）：reward_tag ×2.5 改变固定种子 bot 的
# 构筑/回合轨迹；覆盖收敛读数 checks=4618 / total_checks=4620 / skipped=13，
# Run D rooms=28 / max_room=26 / total_turns=219（两次独立进程一致后钉死）。
# 本条覆盖最终 BOSS P3：P3 段回合数已由 bot 策略收敛，改动怪物血量后需整段重测。
# 2026-12-13 常驻商店库存（第十次改道）：每战歇页常驻入口 + 每幕 2 次库存，
# 开/关/读档不重掷、精英 1 后刷新库存 2；节点 5 去掉 shop 候选（只 event/chest）。
# 库存 roll 消耗奖励随机流，固定种子轨迹随之改变；两次独立进程
# （APPDATA 分别为 smoke_iso_node_1/2）均为 checks=4681 / total_checks=4683 /
# fails=1（就是本条常量）/ skipped=13；Run D 仍 rooms=28 / total_turns=219。
# 2026-12-13 难度中档爬坡（第十一次改道）：节点 ria 改按幕×节点（普通 2/2/3/4 起、
# 精英 4/5/6、幕底 5/6/7、最终 8），固定种子 bot 的战斗轨迹随之改变；
# 两次独立 node quick（日志 .tmp_q_node_ria1/2）均为 checks=4933 / total_checks=4935 /
# fails=2（本条 + Run D 回合常量）/ skipped=13；Run D rooms=28 / max_room=28 / total_turns=215。
# 2026-12-13 遗物单槽（第十二次改道）：本局 BOSS 遗物最多 1 件，自动化整跑按「保留当前」
# 收口，固定种子 bot 失去第二件起的叠加增益，Run D 战斗变长；两次独立 node quick
# （日志 .tmp_quick_node_relic1/2）均为 checks=5829 / total_checks=5831 /
# fails=2（本条 + Run D 回合常量）/ skipped=13；Run D rooms=28 / total_turns=268。
# 2026-12-14 阶段 1 ACT1 重做（第十三次改道）：两次独立 node quick
# （APPDATA 分别为 .tmp_appdata_sr2_node1/2）均为 checks=5990 / total_checks=5992 /
# fails=2（本条 + Run D 回合常量）/ skipped=13；Run D rooms=28 / total_turns=300。
# 2026-12-14 阶段 2 ACT2 普通重做（第十四次改道）：首次 node quick 实测
# checks=6326 / total_checks=6328 / fails=2（本条 + Run D 回合常量）/ skipped=13；
# Run D rooms=28 / total_turns=302；重钉后独立 node quick 复核 checks=6326 / fails=0 一致。
# 2026-12-15 复核 A（第十五次改道）：毒雾/暗行/亵渎 HP 回退方案值（120/120/155）改变固定种子
# bot 的战斗轨迹；首次 node quick 实测 checks=5927 / total_checks=5929 / fails=2
# （本条 + Run D 回合常量）/ skipped=13；Run D rooms=28 / total_turns=273。
# 2026-12-15 阶段 3 ACT3 普通重做（第十六次改道）：首次 node quick 实测 checks=5892 / total_checks=5894 /
# fails=2（本条 + Run D 回合常量）/ skipped=13；Run D rooms=28 / total_turns=284。
# 2026-12-17 阶段 4 ACT2/ACT3 精英 8 只重做（第十七次改道）：首次 node 独立 smoke_root 实测
# checks=5878 / total_checks=5880 / fails=2（本条 + Run D 回合常量）/ skipped=13；
# Run D rooms=28 / total_turns=289。
# 2026-12-18 阶段 5 ACT1/ACT2/ACT3 常规 BOSS 12 只重做（第十八次改道）：首次 node 独立 smoke_root 实测
# checks=5885 / total_checks=5887 / fails=2（本条 + Run D 回合常量）/ skipped=13；
# Run D rooms=28 / total_turns=271。
# 2026-12-20 阶段 6 最终 BOSS 勇者的阴影重做（第十九次改道）：HP 515→535、P1/P2 出击伤害
# 系数 0.21、P3 放下武器与三路和解改变固定种子 bot 轨迹；首次 node 独立 smoke_root 实测
# checks=6067 / total_checks=6069 / fails=2（本条 + Run D 回合常量）/ skipped=13；
# Run D rooms=28 / total_turns=275（末房 peaceful 和解，旧 271）。
# 2026-12-22 阶段 9A 美术/图标/符号改名收口验证（非战斗改动）：当前 HEAD f4e9955d 独立
# node smoke_root 实测 checks=6123 / total_checks=6125 / fails=2（本条 stale 常量 + Run D
# 回合常量实测 290）；Run D rooms=28。旧 89f95c44 隔离 worktree 同口径复测同为 6123/290 且
# PASS/SKIP/ROOM 轨迹逐行一致；重钉为 6123 / 290。
# 2026-12-23 阶段 9B B 目标平衡调值重定（node）：重定前先红，实测 checks=5927 /
#   total_checks=5929 / fails=2（本条 stale 常量 + Run D 回合实测 280），Run D rooms=28；
#   重钉为 checks=5927 / Run D 280 后两次独立进程读数一致且 fails=0（Run D rooms=28 / total_turns=280）。
const EXPECTED_CHECKS_NODE := 5493   # Sprint 6B 后重钉（两次全新独立 node 串行进程均为 5493，skipped=13、Run D 262；旧 5633）

var _fails := 0
var _checks := 0
var _skipped := 0
var _t0 := 0
var _report: Array[String] = []
# Step 8：全流程战利品三选一统计（每次普通/精英胜利都检查一次，汇总后统一断言）。
var _loot_offers := 0
var _loot_bad_ok := 0
var _loot_bad_count := 0
var _loot_bad_mixed := 0
var _loot_bad_text := 0
var _loot_bad_dup := 0
var _loot_double_settle := 0
var _loot_settle_missing := 0
var _growth_offered := 0
var _growth_flow_broken := 0
var _loot_check_pending := false
var _loot_quality := {}
# 口径标志在开局一次性取（node_mode_enabled 是生产 API，不随对局状态变化）。
# 不能用 duel.run_nodes 当口径判据：_probe_boss 会 _reset_run_state()，它把 run_nodes 置空，
# 探针之后再做 meta 断言就会误读成线性口径（2026-12-11 迁移收口实测：checks 11406 被判成「应为 5192」）。
var _node_mode := false


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	_run()


func _run() -> void:
	await get_tree().process_frame
	var duel: DuelController = await _boot()
	if duel == null:
		print("SMOKE|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_node_mode = duel.node_mode_enabled()
	# C4 反证（体验单 2026-12-10）：bot 选卡只看内容，不看卡序。
	var fake_cards := [
		{"kind": "reward_definition", "id": "perk_zeta", "title": "Z"},
		{"kind": "reward_definition", "id": "perk_alpha", "title": "A"},
		{"kind": "reward_definition", "id": "perk_mid", "title": "M"},
	]
	var pick_a: int = duel.room_flow.bot_growth_index(fake_cards)
	var picked_a := String(fake_cards[pick_a].get("id", "")) if pick_a >= 0 else ""
	_check(pick_a >= 0 and picked_a == "perk_alpha",
		"C4 bot 按内容规则选卡（实选 %s）" % picked_a)
	var reordered := [fake_cards[2], fake_cards[0], fake_cards[1]]
	var pick_b: int = duel.room_flow.bot_growth_index(reordered)
	var picked_b := String(reordered[pick_b].get("id", "")) if pick_b >= 0 else ""
	_check(pick_b >= 0 and picked_b == picked_a,
		"C4 打乱卡序不改选择（%s vs %s）" % [picked_b, picked_a])

	await _run_a_survival(duel)
	duel = await _fresh_run_duel(duel)
	if duel == null:
		return
	await _run_b_completion(duel)
	duel = await _fresh_run_duel(duel)
	if duel == null:
		return
	await _run_c_fair_completion(duel)
	duel = await _fresh_run_duel(duel)
	if duel == null:
		return
	await _run_d_coverage(duel)
	_probe_all_bosses(duel)
	_check_loot_summary()
	# 覆盖收敛断言：固定输入下 checks/跳过数恒定，杜绝「某些分支这次没跑到」的静默覆盖下降。
	# gate_checks 在两条 meta 断言之前捕获，是「参与收敛判定」的 checks 数（不含这两条自身）。
	var gate_checks := _checks
	var expect_checks: int = EXPECTED_CHECKS_NODE if _node_mode else EXPECTED_CHECKS
	_check(gate_checks == expect_checks,
		"覆盖收敛：checks 恒为 %d（本次 %d）" % [expect_checks, gate_checks])
	_check(_skipped == _phase_exempt_total(),
		"合法跳过 = 免检清单长度（%d，本次 %d；清单外多一条即红）" % [_phase_exempt_total(), _skipped])

	print("---")
	for line in _report:
		print(line)
	print("SMOKE|RESULT %s (checks=%d total_checks=%d fails=%d skipped=%d)" % [
		"PASS" if _fails == 0 else "FAIL", gate_checks, _checks, _fails, _skipped])
	get_tree().quit(1 if _fails > 0 else 0)


# 每局独立基线（2026-12-12）：同一 duel 连跑 A→D 时，大厅 meta 会带上上一局解锁的
# 武器/护符/图鉴/career（B 局通关后 C 的构筑轨迹随之改道：实测 C 直接跑 164 回合、
# 先跑 B 再跑 C 184 回合）。闸门口径是「空档案 + 固定种子」，所以每局前清大厅存档、
# 丢掉旧 controller 并重建；四局互不依赖，常量才可复现。
func _fresh_run_duel(old: DuelController) -> DuelController:
	if old != null:
		old.queue_free()
		await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	RUN_SAVE.clear_save()
	var d: DuelController = await _boot()
	if d == null:
		print("SMOKE|RESULT FAIL (reboot)")
		get_tree().quit(2)
		return null
	_node_mode = d.node_mode_enabled()
	return d


func _boot() -> DuelController:
	if get_tree().root.get_node_or_null("SaveSystem") == null:
		_fail("SaveSystem autoload 未注册（应随游戏启动存在）")
	var scene_res: PackedScene = load("res://scenes/duel/duel.tscn")
	_check(scene_res != null, "duel.tscn 可加载")
	if scene_res == null:
		return null
	var duel: DuelController = scene_res.instantiate() as DuelController
	_check(duel != null, "duel 根节点为 DuelController")
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(duel.WEAPON_POOL.size() >= 20, "武器池已扫描（%d）" % duel.WEAPON_POOL.size())
	return duel


func _pick_weapons(duel: DuelController) -> Array[String]:
	var out: Array[String] = []
	for want in ["fire_sword", "holy_sword"]:
		for p in duel.WEAPON_POOL:
			if p.ends_with(want + ".tres"):
				out.append(p)
				break
	if out.size() >= 2:
		return out
	var scored: Array = []
	for p in duel.WEAPON_POOL:
		var w: WeaponData = load(p)
		scored.append([w.base_power if w != null else 0.0, p])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	out.clear()
	for s in scored.slice(0, 2):
		out.append(s[1])
	return out


func _setup_loadout(duel: DuelController) -> void:
	duel.selected_loadout.assign(_pick_weapons(duel))
	var consumables: Array[String] = []
	for want in ["heal_potion", "purify_potion"]:
		for p in duel.ITEM_POOL:
			if p.ends_with(want + ".tres"):
				consumables.append(p)
				break
	duel.selected_consumables.assign(consumables.slice(0, 2))
	duel.selected_charms.clear()
	for want in ["guard_charm", "sharp_charm"]:
		for p in duel.ITEM_POOL:
			if p.ends_with(want + ".tres"):
				duel.selected_charms.append(p)
				break
	if duel.selected_charms.is_empty() and not duel.ITEM_POOL.is_empty():
		duel.selected_charms.append(duel.ITEM_POOL[0])
	duel.selected_skills.clear()
	for want in ["recovery", "magic_bolt"]:
		for p in duel.SKILL_POOL:
			if p.ends_with(want + ".tres"):
				duel.selected_skills.append(p)
				break
	if duel.selected_skills.is_empty() and not duel.SKILL_POOL.is_empty():
		duel.selected_skills.append(duel.SKILL_POOL[0])
	duel._confirm_loadout()
	duel.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）


# 特殊房内容与 Draft 随机流已由 forced_run_seed 在生产路径派生（见文件头），
# 测试不再重钉 shop_run_seed / Draft RNG，也不再重建宝箱/事件房。


func _god_hp(duel: DuelController) -> void:
	# 生存助推：只抬玩家血量上限（不改任何伤害结构；_start_room 不重置上限故跨房有效）
	duel.player_hp_max = GOD_HP
	duel.player_hp = GOD_HP


# ---------------------------------------------------------------- L2 驱动

# Sprint 6A 夹具：Run B/C/D 需要直达真·最终首领，注入 12 常规首领已击败记录。
# 只直写 meta 不触发生涯成就/解锁，不消耗 RNG；12 全在 defeated 集合使 unbeaten 为空，pick_boss 回到原全池权重口径（轨迹零漂移）。
func _inject_final_boss_unlock_fixture(duel: DuelController) -> void:
	var paths: Array[String] = duel.regular_boss_paths()
	var car = duel.meta.get("career", {})
	var cd: Dictionary = car if car is Dictionary else {}
	cd["bosses"] = paths.duplicate()
	duel.meta["career"] = cd
	if duel._career != null:
		duel._career._bosses.assign(paths)


func _run_a_survival(duel: DuelController) -> void:
	# W12/R7（2026-12-08）：朴素 bot 只保留「≥3 房」下限——它不负责覆盖长度，
	# 覆盖由 Run D（会通关的 bot + 固定种子）钉死；此处避免把朴素策略的天花板当红门。
	var run_seed := 101
	seed(run_seed)
	duel.forced_run_seed = run_seed
	_setup_loadout(duel)
	var res := await _drive_run(duel, false, false)
	var won: int = int(res["rooms_won"])
	_check(res["terminal"] in ["WON_GAME", "LOST"], "Run A 终局分支合法（%s @ 已胜%d房）" % [res["terminal"], won])
	_check(won >= 3, "Run A 至少清 %d 房（seed=%d，实测 ACT%d 房%d，%s，已胜%d房）"
		% [3, run_seed, int(res["max_act"]), int(res["max_room"]), res["terminal"], won])


func _run_b_completion(duel: DuelController) -> void:
	_inject_final_boss_unlock_fixture(duel)
	seed(202)
	duel.forced_run_seed = 202
	_setup_loadout(duel)
	_god_hp(duel)
	var orig: float = DuelController.BALANCE.player_dmg_mult
	var bal: Resource = DuelController.BALANCE   # 经变量中转赋值（const 链直接成员赋值会被解析器拒绝）
	bal.player_dmg_mult = orig * 40.0
	var res := await _drive_run(duel, true, true)
	bal.player_dmg_mult = orig
	_check(res["terminal"] == "WON_GAME",
		"Run B 打穿整局至元进度三选一（terminal=%s @ 已胜%d房）" % [res["terminal"], int(res["rooms_won"])])
	_check(int(res["rooms_total"]) >= 25, "Run B 房序列 24+真·最终（%d）" % int(res["rooms_total"]))


func _run_c_fair_completion(duel: DuelController) -> void:
	_inject_final_boss_unlock_fixture(duel)
	seed(303)
	duel.forced_run_seed = 303
	_setup_loadout(duel)
	_god_hp(duel)
	var res := await _drive_run(duel, false, true)
	var won: int = int(res["rooms_won"])
	_check(res["terminal"] == "WON_GAME" or won >= 24,
		"Run C 公平通关（terminal=%s，已胜%d/25 房）" % [res["terminal"], won])


# W12/R7：第二端到端驱动——会通关的 bot（god HP + 原生伤害 + 消耗品/技能）固定种子。
# 覆盖钉死：房数 25、到达 ACT3 常规 BOSS（房 24）、总回合常量；任何漂移直接红。
func _run_d_coverage(duel: DuelController) -> void:
	_inject_final_boss_unlock_fixture(duel)
	seed(RUN_D_SEED)
	duel.forced_run_seed = RUN_D_SEED
	_setup_loadout(duel)
	_god_hp(duel)
	var res := await _drive_run(duel, false, true)
	var total_turns: int = int(res["total_turns"])
	var node_mode: bool = _node_mode
	var expect_rooms: int = RUN_D_EXPECT_ROOMS_NODE if node_mode else RUN_D_EXPECT_ROOMS_TOTAL
	_check(int(res["rooms_total"]) == expect_rooms,
		"Run D 房数常量 = %d（实测 %d）" % [expect_rooms, int(res["rooms_total"])])
	_check(int(res["max_room"]) >= RUN_D_MIN_MAX_ROOM,
		"Run D 到达 ACT3 常规 BOSS（≥房 %d；实测 ACT%d 房%d，%s，已胜%d房）"
		% [RUN_D_MIN_MAX_ROOM, int(res["max_act"]), int(res["max_room"]), res["terminal"], int(res["rooms_won"])])
	_check(res["terminal"] == "WON_GAME",
		"Run D 会通关的 bot 打穿整局（terminal=%s @ 已胜%d房）" % [res["terminal"], int(res["rooms_won"])])
	var expect_turns: int = RUN_D_EXPECT_TOTAL_TURNS_NODE if node_mode else RUN_D_EXPECT_TOTAL_TURNS
	if expect_turns > 0:
		_check(total_turns == expect_turns,
			"Run D 回合常量 = %d（实测 %d；漂移即红）" % [expect_turns, total_turns])
	else:
		print("SMOKE|RUND|seed=%d rooms=%d max_room=%d total_turns=%d" % [
			RUN_D_SEED, int(res["rooms_total"]), int(res["max_room"]), total_turns])


# 测试钩子：默认空。子类可在「奖励结算完、进下一房前」重新钉住随机流，
# 避免演出/奖励阶段的全局 RNG 消耗差异污染后续房间（只影响测试驱动）。
func _before_next_room(_duel: DuelController) -> void:
	pass


func _room_budget(duel: DuelController, assist: bool) -> int:
	# 阶段 6（2026-12-20）：真·最终 P3 放下武器，和解 = 有效三连 / 治疗符号 / 恢复·净化消耗品任一。
	# 本 bot 仍以三连策略为主（TripleRule grid 口径：前三列首格同符号且非废铁/金币）；
	# god 驱动末房会通过 _spam_consumables_for_peace 实际消耗 heal/purify 立即和解。
	# assist 的 150 回合预算只用于常规房防卡死；末房对一切驱动统一用常规预算，防卡死上限不变。
	# 节点模式（2026-12-11 迁移收口）：节点路线改变了构筑与随机流，400 回合仍可能错过三连；
	# 末房另给防挂死上限，命中回合数仍由固定种子决定，不改变任何正确性判据。
	if _node_mode and duel._is_run_final(duel.room_index):
		return TURN_BUDGET_NODE_FINAL
	if duel._is_run_final(duel.room_index):
		return TURN_BUDGET_NORMAL
	return TURN_BUDGET_ASSIST if assist else TURN_BUDGET_NORMAL


func _drive_run(duel: DuelController, assist: bool, god: bool) -> Dictionary:
	# 节点模式 ROOMS 随节点逐步追加，胜利结算时已自动推进；线性模式按「下一房」按钮推进。
	# 两套推进语义不能混在一起（否则「刚起的新房」会被误判成终局）。
	if _node_mode:
		return await _drive_run_nodes(duel, assist, god)
	return await _drive_run_linear(duel, assist, god)


func _drive_run_linear(duel: DuelController, assist: bool, god: bool) -> Dictionary:
	var out := {"terminal": "NONE", "rooms_won": 0, "rooms_total": duel.ROOMS.size(), "max_act": 0, "max_room": 0, "total_turns": 0}
	var budget := _room_budget(duel, assist)
	var room_turns := 0
	var last_room := -999
	var just_won := false
	var gold_anchor := int(duel.gold)
	var anvil_anchor := int(duel.meta.get("anvil_points", 0))
	var phase_track := {}
	while not _deadline_hit():
		if duel.game_state == DuelController.FlowState.LOST:
			_log("ROOM|lost|%d|%s" % [duel.room_index + 1, duel.enemy_name])
			duel._on_overlay_button_pressed()      # 失败弹层 → 返回整备（真实路径）
			await get_tree().process_frame
			out["terminal"] = "LOST"
			break
		if duel.game_state == DuelController.FlowState.WON:
			if not just_won:
				_check(duel.enemy_hp <= 0 or duel.peaceful_win, "WON 时敌人死亡或和解（%s）" % duel.enemy_name)
				if duel._is_run_final(duel.room_index):
					_check(duel.peaceful_win, "P-审计 P1：真·最终血锁后必以非暴力和解结算（旁路击杀已封死）")
				out["rooms_won"] = duel.room_index + 1
				out["total_turns"] = int(out["total_turns"]) + int(duel.turn_count)
				_log("ROOM|won|%d|%s|%dturns|gold=%d%s" % [duel.room_index + 1, duel.enemy_name, int(duel.turn_count), int(duel.gold), "|peaceful" if duel.peaceful_win else ""])
				_loot_phase_stats(duel)
				if duel.room_flow.post_battle_active and duel.room_flow.post_battle_has_growth():
					duel.room_flow.auto_pick_post_battle(["growth"])   # M1：有成长时取成长位
				else:
					duel._on_reward_skip_pressed()
				await get_tree().process_frame
				_loot_settle_stats(duel)
				if duel.in_interroom:
					just_won = true                # 清房 → 房间歇态（商店可选）
				elif duel._is_run_final(duel.room_index):
					out["terminal"] = "WON_GAME"   # 末房清完 → 元进度三选一已弹出
					break
				else:
					_fail("非末房 WON 后既无间歇态也非终局（房%d）" % (duel.room_index + 1))
					out["terminal"] = "BROKEN"
					break
			else:
				# 房间歇态：经济入账断言 + 进下一房
				var g2 := int(duel.gold)
				var a2 := int(duel.meta.get("anvil_points", 0))
				_check(g2 >= gold_anchor and a2 >= anvil_anchor,
					"清房入账非负（gold %+d, anvil %+d）" % [g2 - gold_anchor, a2 - anvil_anchor])
				gold_anchor = g2
				anvil_anchor = a2
				just_won = false
				_before_next_room(duel)   # 测试钩子：默认空；子类可在此钉住进房随机流
				duel._on_next_room_pressed()
				await get_tree().process_frame
				# M-02b：跨幕首房前章节头会拦截进房，bot 需确认继续（真人路径由玩家点击/按键）
				# 体验单（2026-12-10）：ACT2/3 必须先选锻魂；bot 固定走淬锋（A2 基线 +16）。
				if duel._chapter_intro != null and duel._chapter_intro.visible:
					duel._chapter_intro.auto_continue("power")
					await get_tree().process_frame
				room_turns = 0
				last_room = -999
				phase_track.clear()
				if god:
					_god_hp(duel)                  # 神血随局保持（防跨局重置路径漏改）
			continue
		# —— PLAYING：打一个回合 ——
		if duel.in_interroom:
			_fail("PLAYING 与房间歇态互斥被破坏（房%d）" % (duel.room_index + 1))
			out["terminal"] = "BROKEN"
			break
		if duel.room_index != last_room:
			last_room = duel.room_index
			# W11a/R7：记录本局真正到达过的最深幕/房（Run A 只作下限；覆盖长度由 Run D 的常量断言负责）。
			if duel.room_index >= 0 and duel.room_index < duel.ROOMS.size():
				out["max_room"] = maxi(int(out["max_room"]), duel.room_index + 1)
				out["max_act"] = maxi(int(out["max_act"]), int(duel.ROOMS[duel.room_index].act))
			room_turns = 0
			budget = _room_budget(duel, assist)
			phase_track.clear()
			_track_init(duel, phase_track)
			_log("ROOM|enter|%d/%s|%s|HP%d" % [duel.room_index + 1, duel.ROOMS[duel.room_index].kind, duel.enemy_name, duel.enemy_hp_max])
		room_turns += 1
		if room_turns > budget:
			_fail("回合超预算卡死（房%d %s，assist=%s，已%d回合）" % [duel.room_index + 1, duel.enemy_name, str(assist), room_turns])
			out["terminal"] = "STUCK"
			break
		if god and duel._is_run_final(duel.room_index):
			# 测试保障：血锁期和解依赖恢复/净化类消耗品——进末房前确保腰带有一支治疗
			var has_heal := false
			for it in duel.consumable_slots:
				var r2: Resource = load(it["path"])
				if r2 != null and r2.effect == "heal":
					has_heal = true
					break
			if not has_heal:
				for p in duel.ITEM_POOL:
					var res: Resource = load(p)
					if res != null and res.effect == "heal":
						duel._consumable_uid += 1
						duel.consumable_slots.append({"path": p, "item_id": res.item_id, "charges": res.charges, "uid": "c%d" % duel._consumable_uid})
						break
			_spam_consumables_for_peace(duel)      # 真·最终 P3 血锁 → 非暴力和解通道
		else:
			_auto_consume(duel)
		var t: String = await _play_one_turn(duel)
		if t != "OK":
			_fail("回合驱动异常 %s（房%d）" % [t, duel.room_index + 1])
			out["terminal"] = t
			break
		_check_invariants(duel, phase_track)
	if _deadline_hit():
		out["terminal"] = "DEADLINE"
		_fail("整体看门狗超时")
	return out


# ---------------------------------------------------------------------------
# 节点模式驱动（2026-12-11 迁移收口）
# 章节头确认 → 岔路选择 → 宝箱/事件/商店/营地结算 → 战斗回合。
# 与线性驱动分开维护：节点模式下 finish_room 已把节点推进到下一间，
# 因此「终局」只能在胜利结算后仍处于 WON 且不在歇态时判定，不能用房号。
# ---------------------------------------------------------------------------
func _drive_run_nodes(duel: DuelController, assist: bool, god: bool) -> Dictionary:
	var out := {"terminal": "NONE", "rooms_won": 0, "rooms_total": 0,
		"max_act": 0, "max_room": 0, "total_turns": 0}
	# full_reset 在节点模式不自动开房，game_state 可能残留上一局的 WON。
	if duel.game_state != DuelController.FlowState.PLAYING:
		duel.game_state = DuelController.FlowState.PLAYING
	var room_turns := 0
	var last_room := -999
	var phase_track := {}
	var settled_room := -2          # 已做胜利结算的房下标（防同一房二次结算）
	var node_steps := 0
	var gold_anchor := int(duel.gold)
	var anvil_anchor := int(duel.meta.get("anvil_points", 0))
	var budget := _room_budget(duel, assist)
	while not _deadline_hit():
		# ① 胜利结算（每房一次）。won_idx 必须先取：结算内 finish_room 会推进节点。
		# 只认战斗房：胜利后节点会立刻进入下一个固定/特殊房（room_index 已变），
		# 那时 game_state 仍是 WON，不能被当成「这间房也赢了」二次结算。
		var cur_kind := ""
		if duel.room_index >= 0 and duel.room_index < duel.ROOMS.size():
			cur_kind = String(duel.ROOMS[duel.room_index].kind)
		if duel.game_state == DuelController.FlowState.WON and settled_room != duel.room_index \
				and cur_kind in ["normal", "elite", "boss"]:
			var won_idx := int(duel.room_index)
			var won_turns := int(duel.turn_count)
			var won_enemy := String(duel.enemy_name)
			settled_room = won_idx
			_check(duel.enemy_hp <= 0 or duel.peaceful_win, "WON 时敌人死亡或和解（%s）" % won_enemy)
			if duel._is_run_final(won_idx):
				_check(duel.peaceful_win, "P-审计 P1：真·最终血锁后必以非暴力和解结算（旁路击杀已封死）")
			out["rooms_won"] = maxi(int(out["rooms_won"]), won_idx + 1)
			out["total_turns"] = int(out["total_turns"]) + won_turns
			_log("ROOM|won|%d|%s|%dturns|gold=%d%s" % [
				won_idx + 1, won_enemy, won_turns, int(duel.gold),
				"|peaceful" if duel.peaceful_win else ""])
			_loot_phase_stats(duel)
			if duel.room_flow.post_battle_active and duel.room_flow.post_battle_has_growth():
				duel.room_flow.auto_pick_post_battle(["growth"])
			else:
				duel._on_reward_skip_pressed()
			await get_tree().process_frame
			_loot_settle_stats(duel)
			var g2 := int(duel.gold)
			var a2 := int(duel.meta.get("anvil_points", 0))
			_check(g2 >= gold_anchor and a2 >= anvil_anchor,
				"清房入账非负（gold %+d, anvil %+d）" % [g2 - gold_anchor, a2 - anvil_anchor])
			gold_anchor = g2
			anvil_anchor = a2
			# 终局：最终 Boss 结算后仍 WON，且没有下一节点可推进。
			if duel._is_run_final(won_idx) and duel.game_state == DuelController.FlowState.WON \
					and not duel.in_interroom:
				out["terminal"] = "WON_GAME"
				break
			room_turns = 0
			last_room = -999
			phase_track.clear()
			if god:
				_god_hp(duel)
			continue
		# ② 歇态：章节头 / 岔路 / 宝箱 / 事件 / 商店 / 营地。
		if duel.in_interroom:
			if not await _node_bot_step(duel):
				_fail("节点歇态无可用推进（房%d，kind=%s）" % [
					duel.room_index + 1,
					String(duel.current_room.kind) if duel.current_room != null else "?"])
				out["terminal"] = "BROKEN"
				break
			node_steps += 1
			if node_steps > 4000:
				_fail("节点推进未收敛（房%d）" % (duel.room_index + 1))
				out["terminal"] = "STUCK"
				break
			continue
		# ③ 战败：走真实失败弹层 → 回整备。
		if duel.game_state == DuelController.FlowState.LOST:
			_log("ROOM|lost|%d|%s" % [duel.room_index + 1, duel.enemy_name])
			duel._on_overlay_button_pressed()
			await get_tree().process_frame
			out["terminal"] = "LOST"
			break
		if duel.game_state != DuelController.FlowState.PLAYING:
			_fail("节点模式未知状态 %d（房%d）" % [int(duel.game_state), duel.room_index + 1])
			out["terminal"] = "BROKEN"
			break
		# ④ 战斗回合（与线性驱动同口径）。
		if duel.room_index != last_room:
			last_room = duel.room_index
			if duel.room_index >= 0 and duel.room_index < duel.ROOMS.size():
				out["max_room"] = maxi(int(out["max_room"]), duel.room_index + 1)
				out["max_act"] = maxi(int(out["max_act"]), int(duel.ROOMS[duel.room_index].act))
			room_turns = 0
			budget = _room_budget(duel, assist)
			phase_track.clear()
			_track_init(duel, phase_track)
			_log("ROOM|enter|%d/%s|%s|HP%d" % [duel.room_index + 1,
				duel.ROOMS[duel.room_index].kind, duel.enemy_name, duel.enemy_hp_max])
		room_turns += 1
		if room_turns > budget:
			_fail("回合超预算卡死（房%d %s，assist=%s，已%d回合）" % [
				duel.room_index + 1, duel.enemy_name, str(assist), room_turns])
			out["terminal"] = "STUCK"
			break
		if god and duel._is_run_final(duel.room_index):
			var has_heal := false
			for it in duel.consumable_slots:
				var r2: Resource = load(it["path"])
				if r2 != null and r2.effect == "heal":
					has_heal = true
					break
			if not has_heal:
				for p in duel.ITEM_POOL:
					var res: Resource = load(p)
					if res != null and res.effect == "heal":
						duel._consumable_uid += 1
						duel.consumable_slots.append({"path": p, "item_id": res.item_id, "charges": res.charges, "uid": "c%d" % duel._consumable_uid})
						break
			_spam_consumables_for_peace(duel)
		else:
			_auto_consume(duel)
		var t: String = await _play_one_turn(duel)
		if t != "OK":
			_fail("回合驱动异常 %s（房%d）" % [t, duel.room_index + 1])
			out["terminal"] = t
			break
		_check_invariants(duel, phase_track)
	if _deadline_hit():
		out["terminal"] = "DEADLINE"
		_fail("整体看门狗超时")
	out["rooms_total"] = duel.ROOMS.size()
	return out


# 节点歇态的单步推进：一次只做一件事。返回 false = 没有可推进的合法动作。
func _node_bot_step(duel: DuelController) -> bool:
	# 章节头（含幕间锻魂）：确认后本幕第一个岔路才会出现。
	if duel._chapter_intro != null and duel._chapter_intro.visible:
		duel._chapter_intro.auto_continue("power")
		await get_tree().process_frame
		return true
	# 路线转轮节点：统一走 spin → advance → stop（node_reel_stop 内部当帧落盘）→ 吸附完成进入。
	if duel.run_nodes != null and duel.run_nodes.is_reel_node() \
			and not duel._node_entered(duel.run_nodes.current_node()):
		duel.run_nodes.prepare_current()
		if duel.run_nodes.route_reel == null or duel.run_nodes.route_reel.cells.is_empty():
			return false
		if duel.run_nodes.reel_requires_spin():
			if duel.run_nodes.route_reel.state == "idle":
				if not duel.node_reel_spin():
					return false
			var stop_after := 0.42 + 0.19 * float(int(duel.run_nodes.index) % 6)
			var cur_e: float = float(duel.run_nodes.route_reel.elapsed)
			duel.run_nodes.route_reel.advance(maxf(0.01, stop_after - cur_e))
			if duel.node_reel_stop().is_empty():
				return false
			duel.run_nodes.route_reel.advance(0.2)
			duel._on_route_reel_settled()
			await get_tree().process_frame
			return true
		duel._on_node_fixed_confirmed()
		await get_tree().process_frame
		return true
	# 固定节点（精英/营地/Boss）：一张确认卡，点击才进入。
	if duel.run_nodes != null and not duel.run_nodes.is_choice_node() \
			and duel.hud.node_fork_visible() and not duel._node_entered(duel.run_nodes.current_node()):
		duel.hud._on_node_fork_card_pressed(0)
		await get_tree().process_frame
		return true
	# 非战斗节点：走真实玩家路径（揭示/放弃/离开/休整），保留原覆盖。
	var kind := String(duel.current_room.kind) if duel.current_room != null else ""
	match kind:
		"chest":
			if not duel._linear_special_done:
				duel._linear_chest_reveal()
				duel._linear_chest_open()
				await get_tree().process_frame
				return true
		"event":
			if not duel._linear_special_done:
				duel.event_abandon()   # 放弃必然合法；事件内容由 t0_event 套件覆盖
				await get_tree().process_frame
				return true
		"shop":
			if not duel._linear_shop_done:
				duel._linear_shop_leave()
				await get_tree().process_frame
				return true
		"camp":
			if not duel._linear_camp_done:
				duel._linear_camp_continue()   # 休整/整理由营地套件覆盖；这里只保证推进
				await get_tree().process_frame
				return true
	# 已结算的特殊/营地：按当前入口（「继续」/「挑战首领」）推进到下一节点。
	if kind in ["chest", "event", "shop", "camp"]:
		duel._on_next_room_pressed()
		await get_tree().process_frame
		return true
	return false


# 节点岔路选卡：覆盖优先（普通 > 精英 > 其它首个），同类型取候选顺序首个（确定性）。
func _node_bot_pick(cands: Array) -> int:
	for want in ["normal", "elite"]:
		for i in cands.size():
			if String((cands[i] as Dictionary).get("kind", "")) == want:
				return i
	return 0


# 真·最终 BOSS 的 P3（终极和解：血锁 1；有效三连 / 治疗符号 / 恢复·净化消耗品任一即和解）判定。
# 只看脚本身份 + 机制私有状态；不读种子、不为 Run D 特判。
func _p3_active(duel: DuelController) -> bool:
	var g = duel.current_gimmick
	if g == null:
		return false
	if not String(g.get_script().resource_path).ends_with("shadow_projection_gimmick.gd"):
		return false
	var p3 = g.get("_phase3")
	return p3 != null and bool(p3)


# P3 目标：三列带子上出现次数最多的非废铁符号（同分取资源路径字典序最小）。
# 只读当前盘面；不读种子。
func _p3_plan(duel: DuelController) -> Dictionary:
	var rs: ReelSystem = duel.reel_system
	var counts := {}
	for r in DuelController.REELS:
		if r >= rs.reel_strips.size():
			continue
		var strip: Array = rs.reel_strips[r]
		for cell in strip:
			var sym = cell[0] if cell is Array else cell
			if sym == null:
				continue
			if String(sym.kind) in TripleRuleRef.TRASH_KINDS:
				continue
			var p := String(sym.resource_path)
			if p == "":
				continue
			counts[p] = int(counts.get(p, 0)) + 1
	if counts.is_empty():
		return {}
	var paths: Array = counts.keys()
	paths.sort()
	var best := ""
	var best_n := -1
	for p in paths:
		if int(counts[p]) > best_n:
			best = String(p)
			best_n = int(counts[p])
	return {"target": best, "count": best_n}


# 该列从当前游标起最近的目标符号格（环形向前扫描；包含当前格）。没有则 -1。
func _p3_target_index(rs: ReelSystem, r: int, target: String) -> int:
	if r >= rs.reel_strips.size() or rs.reel_strips[r].is_empty():
		return -1
	var strip: Array = rs.reel_strips[r]
	var n := strip.size()
	var cur: int = int(rs.reel_cursor[r]) % n
	for d in range(0, n):
		var idx := (cur + d) % n
		var cell = strip[idx]
		var sym = cell[0] if cell is Array else cell
		if sym == null:
			continue
		if String(sym.resource_path) == target:
			return idx
	return -1


# P3 停轮策略：每列等到目标符号格再锁定；该列没有目标符号就停当前格。
# 返回 true = 本帧已由 P3 策略接管（调用方不再走默认「逐帧停列」）。
func _p3_spin_step(duel: DuelController) -> bool:
	if not P3_TRIPLE_BOT:
		return false
	if not _p3_active(duel):
		return false
	var rs: ReelSystem = duel.reel_system
	if not rs.spinning:
		return true
	var plan := _p3_plan(duel)
	if plan.is_empty():
		return false
	var target := String(plan["target"])
	for r in DuelController.REELS:
		if r >= rs.reel_strips.size() or rs.reel_strips[r].is_empty():
			continue
		if rs.reel_stopped[r] or rs.is_absorbing(r) or rs.has_pending_stop(r):
			continue
		var idx := _p3_target_index(rs, r, target)
		if idx < 0:
			rs.lock_reel(r, false, "player")
			continue
		if int(rs.reel_cursor[r]) % rs.reel_strips[r].size() == idx:
			rs.lock_reel(r, false, "player")
	return true


func _play_one_turn(duel: DuelController) -> String:
	duel._on_spin_pressed()
	var waited := 0
	while not _deadline_hit():
		if duel.reel_system.spinning:
			# P3 有效三连目标策略（仅真·最终 BOSS 的 P3 生效）；其余房保持原「逐帧停列」。
			if not _p3_spin_step(duel):
				duel._on_spin_button_pressed()     # 每帧按一次停列（确定性节奏）
		elif not duel._busy:
			if waited > 400:
				print("PROBE|spin resolved after %d extra waits" % waited)
			return "OK"
		waited += 1
		if waited == 240:
			print("PROBE|WAIT spinning=%s busy=%s stopped=%s frozen=%s pend=%d/%d/%s/%s state=%s" % [
				str(duel.reel_system.spinning), str(duel._busy), str(duel.reel_system.reel_stopped),
				str(duel.frozen_cols), duel.pending_jam_reel, duel.pending_lock_reel,
				str(duel.pending_chaos), str(duel.pending_auto_stop), str(duel.game_state)])
		if waited == 480:
			print("PROBE|STALL confirmed — dump reel internals")
		await get_tree().process_frame
	return "DEADLINE"


func _auto_consume(duel: DuelController) -> void:
	# 最小生存策略：低血用治疗、干扰声明时用净化——走真实 consumable_system.use 链路
	if duel.player_hp < duel.player_hp_max * 4 / 10:
		if _use_first_effect(duel, "heal"):
			return
	var interfered: bool = duel.pending_jam_reel >= 0 or duel.pending_lock_reel >= 0 \
		or duel.pending_chaos or duel.pending_auto_stop
	if interfered:
		_use_first_effect(duel, "purify")


func _spam_consumables_for_peace(duel: DuelController) -> void:
	# 真·最终 P3：HP 锁 1 后普通伤害无法击杀；阶段 6 起 P3 放下武器，heal_potion / purify_potion
	# 实际消耗（经 consumable_system.use 成功路径）立即触发和解，本函数在末房 P3 用真实消耗链路
	# 覆盖该路径；cleanse 仍保留作腰带使用链路探针（不触发和解）。重转卷轴等异步物品不在此列。
	# 以 gimmick 的 _phase3（P3 是否已进入）为准，而不是敌人 HP 比例。
	# 2026-12-03：_phase3 同名不同义——只有「勇者的阴影」是和解，abyss_erosion 等是战斗阶段。
	# 调用点已由 duel._is_run_final() 限定在末房，今天行为不变；此处按脚本身份收口，
	# 防止未来末房机制漂移后误烧恢复/净化品（回归见 counterplay_test 的 _test_p3_gate）。
	var g = duel.current_gimmick
	if g == null:
		return
	if not String(g.get_script().resource_path).ends_with("shadow_projection_gimmick.gd"):
		return
	var p3 = g.get("_phase3")
	if p3 == null or not bool(p3):
		return
	var snapshot := duel.consumable_slots.duplicate()
	for it in snapshot:
		var res: Resource = load(it["path"])
		if res == null or not (res.effect in ["heal", "purify", "cleanse"]):
			continue
		var guard := 0
		while duel.consumable_slots.has(it):
			# 2026-09-22 修：ConsumableSystem.use() 在非 PLAYING 时直接 return（不扣次、不移除槽位）。
			# 第一支恢复品触发非暴力和解后 game_state 即离场，若腰带里还有第二支同类物品，
			# 本 while 永不退出 → CPU 100% 空转、日志停在「已用尽，移出腰带」，整套 smoke 假死。
			if duel.game_state != DuelController.FlowState.PLAYING:
				return
			duel.consumable_system.use(it["uid"])
			# T3-J4：治疗消耗品每房一次；同一房内后续治疗会被拒绝且不移除槽位，
			# 不能再用 while 等它消失（否则 guard 必然超限）。用完本房唯一一次即停。
			if String(res.effect) == "heal" and bool(duel.heal_consumable_used_this_room):
				break
			guard += 1
			if guard > 64:   # 兜底：测试绝不允许挂死
				_fail("消耗品刷取未收敛（uid=%s，仍未被移除）" % str(it.get("uid", "?")))
				return


func _use_first_effect(duel: DuelController, effect: String) -> bool:
	for it in duel.consumable_slots:
		var res: Resource = load(it["path"])
		if res != null and res.effect == effect:
			duel.consumable_system.use(it["uid"])
			return true
	return false
func _check_invariants(duel: DuelController, phase_track: Dictionary) -> void:
	# 2026-12-01：敌人血量非负改为**无条件**断言——致死伤害已在 apply_enemy_damage 钳到 0，
	# 任何超杀都不该留下负血；此前只在 PLAYING 采样，超杀若恰好落在过渡回合就漏检。
	# 上限仍只在战斗态检查（本回合内已翻 WON/LOST 的过渡回合允许溢出）。
	_check(duel.enemy_hp >= 0, "敌人血量非负（%d/%d @%s）" % [duel.enemy_hp, duel.enemy_hp_max, duel.enemy_name])
	if duel.game_state == DuelController.FlowState.PLAYING:
		_check(duel.player_hp <= duel.player_hp_max and duel.player_hp >= 0, "玩家 HP 界内")
		_check(duel.enemy_hp <= duel.enemy_hp_max,
			"敌人血量不超上限（%d/%d @%s）" % [duel.enemy_hp, duel.enemy_hp_max, duel.enemy_name])
	_check(duel.enemy_armor >= 0, "护甲非负")
	_check(duel.player_shield >= 0, "玩家护盾非负")
	_check(int(duel.gold) >= 0, "金币非负")
	_check(int(duel.meta.get("anvil_points", 0)) >= 0, "铁砧点非负")
	# 相位布尔单调：一旦翻 true 不许回 false（跨回合观察）
	if duel.current_gimmick == null:
		return
	for name in phase_track.keys():
		var now_v = duel.current_gimmick.get(name)
		if now_v == null:
			continue
		if bool(now_v) and not bool(phase_track[name]):
			phase_track[name] = true
			_log("PHASE|%s|%s→true" % [duel.current_gimmick.get_script().get_global_name(), name])
		elif not bool(now_v) and bool(phase_track[name]):
			_fail("相位回退 gimmick.%s true→false" % name)


func _track_init(duel: DuelController, track: Dictionary) -> void:
	track.clear()
	if duel.current_gimmick == null:
		return
	for p in duel.current_gimmick.get_script().get_script_property_list():
		if String(p.name).begins_with("_phase") and p.type == TYPE_BOOL:
			track[p.name] = bool(duel.current_gimmick.get(p.name))


# ---------------------------------------------------------------- L3 探针

func _probe_all_bosses(duel: DuelController) -> void:
	var bosses: Array[RoomData] = []
	for r in duel.ALL_ROOMS:
		if r.kind == "boss":
			bosses.append(r)
	_log("PROBE|count|%d" % bosses.size())
	for r in bosses:
		_probe_boss(duel, r)


func _probe_boss(duel: DuelController, r: RoomData) -> void:
	seed(7000 + int(r.act) * 100 + r.name.hash() % 97)
	duel._reset_run_state()
	var rooms: Array[RoomData] = [r]
	duel.ROOMS = rooms
	duel._build_pool(duel.selected_loadout)
	duel._start_room(0)
	duel.player_hp_max = GOD_HP
	duel.player_hp = GOD_HP
	duel.player_shield = 0
	var g = duel.current_gimmick
	_check(g != null, "%s gimmick 实例化" % r.name)
	if g == null:
		return
	var flipped := {}
	for i in 4:
		duel._begin_player_turn()
		duel.enemy_system.take_turn()
		_check(duel.player_hp >= 0, "%s 第%d轮敌攻后状态一致" % [r.name, i + 1])
		duel.player_hp = GOD_HP    # 探针专注相位机
	# 逐阈值压血：跨 _phase2/_phase3 血线后 on_damaged 应置位对应布尔。
	# 字段缺失/为零**只**在显式免检清单内才合法 SKIP；清单外一律 FAIL。
	for stage in [["2", "_phase2_hp_ratio", "_phase2"], ["3", "_phase3_hp_ratio", "_phase3"]]:
		var ratio_v = g.get(stage[1])
		var flag: String = stage[2]
		if ratio_v == null or float(ratio_v) <= 0.0:
			var why := _phase_exempt_reason(r.name, stage[1])
			if why == "":
				_fail("%s 缺 %s 且不在免检清单（新 BOSS 必须显式登记，不得默默跳过）" % [r.name, stage[1]])
			else:
				_skip("%s 设计上无 %s（免检：%s）" % [r.name, stage[1], why])
			continue
		duel.enemy_hp = maxi(1, int(float(duel.enemy_hp_max) * float(ratio_v)) - 1)
		g.on_damaged(duel, 5)
		var fv = g.get(flag)
		if fv != null:
			_check(bool(fv), "%s 跨越 %s → %s 置位" % [r.name, stage[1], flag])
			flipped[flag] = true
		else:
			_fail("%s 有 %s 但没有 %s 标志（相位实现不完整）" % [r.name, stage[1], flag])
	g.on_special_triple(duel)
	if g.has_method("on_turn_resolved"):
		g.on_turn_resolved(duel)
	for i in 2:
		duel._begin_player_turn()
		duel.enemy_system.take_turn()
		duel.player_hp = GOD_HP
	for name in flipped.keys():
		var still = g.get(name)
		_check(still != null and bool(still), "%s %s 保持置位" % [r.name, name])
	_log("PROBE|ok|%s|phases=%s" % [r.name, ",".join(flipped.keys()) if not flipped.is_empty() else "cycle-only"])


# 免检清单查询：返回 "" = 不在清单（探针应判 FAIL）。
func _phase_exempt_reason(boss_name: String, field: String) -> String:
	return BossPhaseExempt.reason(boss_name, field)


# 免检清单总长度 = 本次运行合法的 skipped 上限/定值。
func _phase_exempt_total() -> int:
	return BossPhaseExempt.total()


# ---------------------------------------------------------------- 工具

# Step 8：普通/精英胜利后的战利品三选一检查（只在 bot 结算前读，不改任何状态）。
func _loot_phase_stats(duel: DuelController) -> void:
	if not duel.room_flow.post_battle_active:
		return
	_loot_check_pending = true
	_loot_offers += 1
	var view: Dictionary = duel.room_flow.loot_view()
	if not bool(view.get("ok", false)):
		_loot_bad_ok += 1
	var opts: Array = view.get("options", [])
	if opts.size() != 3:
		_loot_bad_count += 1
	var q := String(view.get("quality", ""))
	_loot_quality[q] = int(_loot_quality.get(q, 0)) + 1
	var paths := {}
	for o in opts:
		var od: Dictionary = o
		# 2026-11-20 更新：新 Draft 系统单卡品质独立，不再要求三项同层；
		# 改统计"候选缺少合法品质名"作为异常。
		if String(od.get("quality_name", "")) == "":
			_loot_bad_mixed += 1
		if String(od.get("result", "")) == "" or String(od.get("condition", "")) == "":
			_loot_bad_text += 1
		if String(od.get("kind", "")) == "item":
			var p := String(od.get("path", ""))
			if paths.has(p):
				_loot_bad_dup += 1
			paths[p] = true
	if duel.room_flow.post_battle_has_growth():
		_growth_offered += 1


# bot 结算之后：本房战利品必须已结算且不可重复结算，成长位不能把流程卡住。
func _loot_settle_stats(duel: DuelController) -> void:
	if not _loot_check_pending:
		return
	_loot_check_pending = false
	if not duel._reward_system._loot_settled:
		_loot_settle_missing += 1
	else:
		var dup: Dictionary = duel._reward_system.settle_loot_offer(0)
		if bool(dup.get("ok", false)) or String(dup.get("reason", "")) != "already_settled":
			_loot_double_settle += 1
	if duel.room_flow.post_battle_active:
		_growth_flow_broken += 1


func _check_loot_summary() -> void:
	_check(_loot_offers > 0, "全流程出现战利品三选一（%d 次）" % _loot_offers)
	_check(_loot_bad_ok == 0, "战利品三选一全部生成成功（失败 %d）" % _loot_bad_ok)
	_check(_loot_bad_count == 0, "战利品始终恰好三项（违例 %d）" % _loot_bad_count)
	_check(_loot_bad_mixed == 0, "战利品每项都有合法品质名（缺失 %d）" % _loot_bad_mixed)
	_check(_loot_bad_text == 0, "战利品每项都有条件与结果文本（缺项 %d）" % _loot_bad_text)
	_check(_loot_bad_dup == 0, "战利品同组无重复路径（重复 %d）" % _loot_bad_dup)
	_check(_loot_settle_missing == 0, "每次战利品都已结算（漏结算 %d）" % _loot_settle_missing)
	_check(_loot_double_settle == 0, "战利品重复结算被拒（漏拒 %d）" % _loot_double_settle)
	_check(_growth_flow_broken == 0, "成长位出现后流程正常收尾（中断 %d / 触发 %d）"
		% [_growth_flow_broken, _growth_offered])
	_log("LOOT|offers=%d|%s|growth=%d" % [_loot_offers, _quality_line(), _growth_offered])


func _quality_line() -> String:
	var bits: Array[String] = []
	for q in LootSourceTable.QUALITIES:
		bits.append("%s=%d" % [q, int(_loot_quality.get(q, 0))])
	return "|".join(bits)


func _log(line: String) -> void:
	_report.append("SMOKE|" + line)


func _deadline_hit() -> bool:
	return Time.get_ticks_msec() - _t0 > DEADLINE_MS


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("PASS  ", label)
	else:
		_fails += 1
		printerr("FAIL  ", label)


func _fail(label: String) -> void:
	_checks += 1
	_fails += 1
	printerr("FAIL  ", label)


# 合法跳过（周期型相位机没有 _phase2/_phase3 字段）：只报数，不计入 checks。
func _skip(label: String) -> void:
	_skipped += 1
	print("SKIP  ", label)


# M1：战后成长由三槽屏统一处理；bot 的选择在 _drive_run 内直接走 auto_pick_post_battle。
