# W15 · A2 含成长存活（尺子 B + 宝箱/事件/战后选择/营地/商店）

> 阶段 9B 复核：本目录 `survival_results.json` 为阶段 9B 收口工作树（12 只 B 目标调值后；玩家侧/商店/A2 策略未改；`--node=1 --hp=110 --seeds=2001..2020 --speed=20`，隔离 APPDATA/TEMP）重跑结果；
> 与阶段 7 `docs/_evidence/monster_stage7_2026-12-20/a2_node/survival_results.json` 逐字段一致（60 acts / 433 rows，rows/acts 完全相同；A2 只记录、不设目标、不阻塞）。
> 运行日志：`run.log`（`W15SURV|DONE|rows=433|acts=60`，rc=0）；本单只读记录，未调 A2/玩家侧数值。

> 夹具：每幕独立起局，真实 110 HP；尺子 B 初始构筑（ACT1 B1 / ACT2 B2 / ACT3 B3）；
> 真实 `duel.ROOMS` 房序；宝箱全开、事件按可支付交易、营地休整、
> 战后 Draft 按冻结策略选择、HP<60% 时商店买第一件可负担治疗。
> 策略先写死在 `w15_strategy.md`；跑后未改。
> 种子：20 个（2001–2020），每幕每种子一局。

## 指标 A / C（幕终 HP 与死亡）

| 幕 | 幕跑 | 死亡 | 幕终 HP≥60% | 幕终 HP 中位 | 判据 A | 判据 C |
|---|---|---|---|---|---|---|
| ACT1 | 20 | 18 | 0/20 | 0.000 | ❌ | ❌ |
| ACT2 | 20 | 20 | 0/20 | 0.000 | ❌ | ❌ |
| ACT3 | 20 | 20 | 0/20 | 0.000 | ❌ | ❌ |
| 合计 | 60 | 58 | 0/60 | 0.000 | ❌ | ❌ |

## 指标 B（连续 3 房不治疗不死）

| 幕 | 窗口数 | 通过 | 通过率 |
|---|---|---|---|
| ACT1 | 100 | 23 | 23.0% |
| ACT2 | 100 | 0 | 0.0% |
| ACT3 | 100 | 0 | 0.0% |
| 合计 | 300 | 23 | 7.7% |

- 三房均不死（不要求不治疗）：45/300（15.0%）
- 三房均未治疗（不要求不死）：180/300（60.0%）
- 判据：通过率 ≥80% → **FAIL**

## 死亡位置（Top）

| 幕 | 房型 | 怪物 | 次数 |
|---|---|---|---|
| ACT1 | elite | 锈铁傀儡 | 12 |
| ACT3 | normal | 黑曜壁垒 | 4 |
| ACT3 | normal | 深渊蛮兵 | 4 |
| ACT2 | normal | 亵渎书吏 | 4 |
| ACT3 | normal | 虚空回响 | 3 |
| ACT3 | normal | 熔壳壁垒 | 3 |
| ACT2 | normal | 暗行游侠 | 3 |
| ACT2 | normal | 迷面诡匠 | 2 |
| ACT3 | normal | 圣辉游侠 | 2 |
| ACT2 | normal | 圣壳壁垒 | 2 |
| ACT2 | normal | 铁臂蛮兵 | 2 |
| ACT3 | normal | 深渊诡匠 | 2 |
| ACT2 | normal | 迷魂灯笼 | 2 |
| ACT1 | elite | 寒铁精英 | 2 |
| ACT2 | elite | 邪颂祭司 | 2 |

## CAP（120 拍未决，单独记录）

| 幕 | 房型 | 怪物 | 次数 |
|---|---|---|---|
| ACT1 | boss | 碎裂石像鬼 | 1 |
| ACT2 | normal | 暗行游侠 | 1 |
| ACT2 | elite | 邪颂祭司 | 1 |
| ACT2 | normal | 毒雾术士 | 1 |

## 成长 / 商店 / 消耗品读数

- 战后/宝箱/事件选择记录：120 次。
- 商店购买：1 件，总花费 5 金。
- 消耗品使用：93 次。
- 幕终最大 HP 分布：110 HP × 58；120 HP × 2

| 来源 | 选择类型 | 次数 |
|---|---|---|
| battle | run_symbol_bonus | 40 |
| battle | pick_perk | 22 |
| battle | symbol_effect_bonus | 17 |
| battle | skip | 15 |
| battle | weapon_acquire | 8 |
| battle | run_power_bonus | 4 |
| chest | active | 4 |
| battle | shield_next_battle | 3 |
| battle | heal | 3 |
| chest | passive | 2 |
| chest | weapon | 2 |

## 结论

- 指标 A：0/60 幕跑达到幕终 HP≥60%，**未通过**。
- 指标 B：23/300 个 3 房窗口不治疗不死（7.7%），**未通过**。
- 指标 C：尺子 B 下被打死 58 次，**未通过**。

> 限制：每幕独立从 110 HP + 尺子 B 起局；ACT2/ACT3 不继承上一幕的 HP/成长。
> 因此本读数仍不是「整局连续跑」的真实玩家生存率；它回答的是「同幕内接入奖励/成长后能否活」。
