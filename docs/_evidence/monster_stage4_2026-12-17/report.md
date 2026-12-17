# 阶段 4 · ACT2/ACT3 精英 8 只回报（2026-12-17）

> 范围：仅 ACT2/ACT3 精英 8 只；ACT1 精英、ACT2/ACT3 普通、常规 BOSS、最终 BOSS、玩家侧全部冻结未改。
> 开工 HEAD：`758d8cfa`；代码/测试/常量 HEAD：`aea2fd52`。

## 1. 边界与口径

- 口径声明：`tests/data/act2_3_elite_stage4_policy.json`（stage=4，scope=`ACT2/ACT3 elites only`）。
- 标准口径：标准 S3、真实 110 HP、种子 2001–2020；每只至少 1 个真实 S3 通关样本，不得 100% 死亡；
  无未预告满血一击、无法操作状态、无通关样本为硬失败；A2 只记录不阻塞。
- 方向性读数：真实净损 12–30%、目标长度 6–9 回合仅作方向记录，不硬卡；精英允许比普通更难。
- 禁止项均已遵守：无整类乘 HP/ATK；无锁血/复活/伤害上限；未换种子/删样本；未靠大 HP 过线；
  未给已完成高 HP 薄化怪追加第二套补偿机制；未改玩家侧（`git diff 758d8cfa..HEAD -- resources/rooms`
  仅 8 只 ACT2/ACT3 精英房 + 共用的 `scripts/battle/gimmicks/w9_elite_gimmick.gd` 按 trait 拆分修改）。
- 变更全部落 BASE 值：房资源 `hp/atk/armor/gimmick_params` 与 `w9_elite_gimmick.gd` 对应 trait 分支；
  玩家侧 ria/商店/遗物/奖励/装备/房间/Draft/治疗/护盾均未动。

## 2. 8 只旧 → 新数值与机制

| 幕 | 怪物 | HP 旧→新 | ATK 旧→新 | 护甲/机制甲 旧→新 | 机制变更（正例/反例见 §4） |
|---|---|---|---|---|---|
| ACT2 | 深渊咒师 `a2_elite_hexer_dark` | 150（原型）→173（×1.15） | 13→13 | 0→0 | 强化攻击 ×1.3→×1.45；锁列+注废→强化必兑现→恢复拍（净化不取消强化） |
| ACT2 | 炎爆群王 `a2_elite_swarmking_fire` | 244→260 | 6→6 | 0→0 | P2 阈值 40%→45%；补甲 20→28；P2 直伤 ×0.85→×0.90；自损保持不致死 |
| ACT2 | 深渊咏者 `abyssal_cantor` | 205→225 | 18→18 | 20→28 | 固定锁列咏唱→下一拍重击；打断后下一轮仍可再次咏唱（底座行为，本次补摘要/读数） |
| ACT2 | 邪颂祭司 `blasphemy_priest` | 255→270 | 6→6 | 0→0 | 自损 5%→4%；玩家毒 +2→+3；本次重击 ×1.5 真实预告 |
| ACT3 | 终末庄家 `a3_elite_trickster_dark` | 155（原型）→178（×1.15） | 15→15 | 0→0 | 反噬代价 2%→3% maxHP；收注重击 ×1.25 |
| ACT3 | 圣盾守关 `a3_elite_warden_light` | 140→190 | 14→14 | 资源甲 0（原型 18）→0；入场甲 20→30 | 强化重击 ×1.5→×1.65；破甲取消强化并开 1 拍恢复窗（底座已有） |
| ACT3 | 湮灭领主 `annihilation_lord` | 395→360 | 26→10\* | 0→0 | 自损 8%→6%；虚弱拍 ×0.7→×0.8；循环成长上限 +30%→+40% |
| ACT3 | 终焉守望 `final_watcher` | 250→285 | 24→10\* | 28→32 | 重击附加 20% 护盾穿透；目盲普攻→锁列→锁后重击 |

\* ATK 必要修复说明：湮灭领主原 ATK 26 / 终焉守望原 ATK 24 在标准 S3 真实 110 HP 下初始均 100% 死亡且无通关样本
（领主首拍重击即满血致死）。按 §1/§3 硬规则「不得 100% 死亡/必须修出通关样本、不得靠大 HP 过线」，
仅对本只下调 ATK 至 10（未改其他 6 只 ATK、未加 HP、未加血锁/复活/上限）。试测 ATK 8 时领主 5/20、守望 5/20 通关且保留目标长度；
最终 ATK 10 读数见 §3。

## 3. 标准 S3 真实 110 HP 读数（20 场/只，种子 2001–2020）

数据源：`docs/_evidence/monster_stage4_2026-12-17/raw/s3_real_actall.json` → `tests/data/act2_3_elite_stage4_measured.json`。
「S3 中位」为 W12BAND 旧口径击杀回合；净损取真实口径 `net_hp_capped_med / net_pct_med`（封顶 110 HP，不用 1M HP `damage_taken` 冒充），
死亡意图只统计 `LOST` 场次。

| 怪物 | S3 旧→新中位（近 ±1%） | 真实净损 中位 HP / % | 真实通关/死亡（20 场） | 真实 110 HP 死亡意图 Top | CAP / 结果 |
|---|---|---|---|---|---|
| 深渊咒师 | 4.0→5.0（100%） | 61 / 55.45% | 14 WON / 6 LOST（死亡 30%） | heavy×6 | 0 / 无 100% 死亡 |
| 炎爆群王 | 6.0→6.0（100%） | 17 / 15.45% | 20 WON / 0 LOST（死亡 0%） | — | 0 / 通过 |
| 深渊咏者 | 5.0→5.0（100%） | 44 / 40.00% | 20 WON / 0 LOST（死亡 0%） | — | 0 / 通过 |
| 邪颂祭司 | 3.0→4.0（100%） | 19 / 17.27% | 20 WON / 0 LOST（死亡 0%） | — | 0 / 通过 |
| 终末庄家 | 11.0→13.5（95%） | 110 / 100.00% | 1 WON / 19 LOST（死亡 95%） | heavy×19 | 0 / 有通关样本 |
| 圣盾守关 | 13.0→16.0（25%，例外） | 110 / 100.00% | 4 WON / 16 LOST（死亡 80%） | heavy×16 | 0 / 有通关样本 |
| 湮灭领主 | 9.5→11.0（90%） | 110 / 100.00% | 5 WON / 15 LOST（死亡 75%） | heavy×15 | 0 / 有通关样本 |
| 终焉守望 | 10.0→11.0（100%） | 110 / 100.00% | 3 WON / 17 LOST（死亡 85%） | heavy×17 | 0 / 有通关样本 |

- 8/8 均有至少 1 个真实 S3 110 HP 通关样本，无 100% 死亡；无 120 拍 CAP；无无法操作；均非未预告满血一击。
- 真实回合中位（S3）：咒师 5、群王 6、咏者 5、祭司 4、庄家 6、守关 6、领主 7、守望 9；目标 6–9 只作方向记录。
- 真实净损方向：群王 15.45%、祭司 17.27% 在 12–30% 方向带内；咒师 55.45%、咏者 40.00% 及 ACT3 四只 100.00%
  高于方向带（精英允许更难，方向性不硬卡，只记录）；未用 1M HP `damage_taken` 冒充净损。
- 单拍最高重击（含强化/穿透，真实 110 HP 下 node ria 有效值）：咒师 61、群王 18、咏者 56、祭司 27、
  庄家 80、守关 99、领主 59、守望 42，均 < 110 HP，无未预告满血一击。
- 三拍/三列/血锁：8 只精英每 3 拍至少 1 拍完整直接攻击；每拍仅 1 个主控、无新增复合声明/额外 RNG；
  不存在三列同时不可操作或锁血下限；由新测试 C 组与 `smoke_lint` 双重覆盖。

## 4. 机制正例 / 主动反制反例证据

新增测试（`tests/act2_elite_mechanic_test.tscn` / `tests/act3_elite_mechanic_test.tscn`，A 口径 + B 逐只正反例 + C 三拍/三列/血锁）：

- ACT2（`ACT2ELITE|RESULT PASS (checks=116 fails=0)`）：
  - 咒师正例：锁列+注废→强化必兑现 ×1.45；主动反制/反例：净化不取消强化；恢复拍不追加干扰/控制；三拍合法。
  - 群王正例：自损 3% 不致死、HP<45% 切冰补 28 甲、P2 直伤 ×0.90；反例：破甲清空护甲后不复活；P2 阈值边界。
  - 咏者正例：固定锁列咏唱→下一拍重击；主动反制：另外两列对子/同元素打断并清空护甲、退化为普攻；
    反例：打断后下一轮仍可再次咏唱、非对子不触发打断。
  - 祭司正例：每 4 拍第 2 拍自损 4% 不致死、玩家 +3 毒、重击 ×1.5 真实预告；反例：净化毒后下轮仍按节律预告；
    自损不会自杀。
- ACT3（`ACT3ELITE|RESULT PASS (checks=117 fails=0)`）：
  - 庄家正例：反噬 3% maxHP（1000→970）、收注重击 ×1.25；主动反制：换符号/净化结束反噬；反例：同符号真实支付代价、
    跟注拍普通攻击不吃倍率。
  - 守关正例：入场甲 ≥30、L 拍 +10 甲并锁列、A 拍真实攻击、H 拍 ×1.65；主动反制：破甲取消强化并开恢复窗；
    反例：破甲后重击回基准 ×2.0。
  - 领主正例：重击每循环 +10% 上限 +40%、自损 6% 不致死、虚弱拍 ×0.8；主动反制：眩晕打断本次重击/虚弱；
    反例：自损不致死、虚弱拍不追加干扰。
  - 守望正例：目盲拍只普攻、锁 1 列、锁后重击附加 20% 护盾穿透；主动反制：净化目盲；反例：普攻/无锁重击不穿透、
    护盾按穿透比例正常结算。

既有测试同步重钉并通过：

- `tests/elite_combo_test.tscn`：PASSED 149 / FAILED 0；
- `tests/w9_elite_mechanic_test.tscn`：`W9M|RESULT PASS (checks=277 fails=0)`；
- `tests/w12_band_contract_test.tscn`：`W12BAND|RESULT PASS (checks=1328 fails=0)`；
- `tests/t3k_intent_profile_test.tscn`：`T3K|RESULT PASS (checks=27 fails=0)`，快照重钉
  `04ce810f...`（阶段 3）→`d3abeceb91f6f472c0650215deaebfbfd629d0fb65baaffd2185a67159ea1b8a`
  （rooms 61 / archetypes 21 / probes 75 / chars 28353；两次独立进程一致）；
- `tests/smoke_lint.gd`：PASSED 1662 / FAILED 0（ACT1/ACT2/ACT3 全部规则硬失败，allowlist entries=[]）；
- `tests/curriculum_test.gd`：PASSED 217 / FAILED 0（阶段 4 ACT2 精英断言同步：咒师 ×1.45、群王 P2 45%/28 甲/×0.90、祭司 4%/+3 毒）。

## 5. W12BAND · ACT2/ACT3 精英重钉与归档

- 活跃唯一数据：`tests/data/monster_band_final.json`（stage=`stage4_act2_3_elite_reband`，
  measure_source=`stage4 god+real s3 seeds 2001-2020`）+ `tests/data/monster_band_exceptions.json`。
- 旧 ACT2/ACT3 精英行/带/cells/例外只读归档：`docs/_evidence/monster_stage4_2026-12-17/archive_act2_3_elite_bands.json`，
  不并行生效；`tools/monster_stage4_merge.py` 硬断言其余 53 行与所有非 scope 带/cells/例外逐字段不变。

| 幕 | 类型 | 旧带（中位，覆盖） | 新带（中位，覆盖） | 宽 | 每只 ±1 覆盖≥80% |
|---|---|---|---|---|---|
| 2 | elite | 3–6（4.0，100%） | **4–6（5.0，100%）** | 2 | 4/4 全部 ≥80%（100/100/100/100） |
| 3 | elite | 9–12（10.0，75%） | **11–14（11.0，75%）** | 3 | 3/4 ≥80%（庄家95/领主90/守望100）；守关 25% 登记例外 |

- 新例外（只 scope 内 1 条，旧例外同只替换，不并行）：
  `圣盾守关` class=`未落带（阶段 4 实测）`，理由「中位 16.0 > 上限 14（旧口径击杀回合）；±1 覆盖 25.0% < 80.0%」。
  非 scope 例外 `余烬傀儡` 字段原样保留。
- cells 已按 scope 重算并写入活跃数据；单只读数见 §3。

## 6. 三条反例（均先红后还原）

日志：`docs/_evidence/monster_stage4_2026-12-17/negative/`

1. `1_act3_no_clear_caliber.log`：把 ACT3 终末庄家读数改为真实 S3 死亡 100%/通关 0 →
   `ACT3ELITE|RESULT FAIL (checks=117 fails=2)`：`A 终末庄家 真实 S3 110 HP 有通关样本`、`A ... 非全灭` 红；
2. `2_large_hp_policy.log`：把 ACT3 湮灭领主读数 HP 改为 99999（试图大 HP 过线）→
   `ACT3ELITE|RESULT FAIL (checks=117 fails=2)`：`A ... 不得靠大 HP 越线（base=360 ≤ limit=360）` 与读数一致项红；
3. `3_elite_allowlist.log`：制造 ACT3 精英循环违规并写入 `monster_rule_allowlist.json` 永久豁免 →
   `PASSED 1660 / FAILED 4`：`FAIL ACT3 不允许放行：每三拍直接攻击规则 ... (rhythm)`、
   `FAIL ACT3 不允许放行：循环无连续强控 ... (strong_streak)`、过期/未命中条目红。
   测试后 `final_watcher.tres` 与 allowlist 已逐字节还原。

## 7. 全量双口径夹具与 A2 / Run D

- 阶段 0 双口径夹具重跑 61 配置：6 构筑 × god/real 12 个 raw JSON，5840 对；
  `tools/monster_stage0_verify.py`：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0` PASS；
  `manifest.json` 61 PASS（`MONSTERMANIFEST|RESULT PASS total=61 normal=36 elite=12 boss=12 final=1 fails=0`）。
  `baseline_61.json` / `anomalies.json`（48 条）已重生成；阶段 4 作用域只替换 8 只精英行，其余行来自阶段 3 未动数据。
- A2 含成长存活（node，20 种子 × 3 幕，真实 110 HP，--hp=110，一次进程；只记录不阻塞）：
  合计死亡 58/60、A 0/60、B 23/300（7.7%）、ACT1/2/3 B=23/100、0/100、0/100、
  三房均不死 45/300、三房均未治疗 180/300、CAP 4、ACT2/ACT3 死亡 20/20；
  对比阶段 3：合计死亡/A/B 不变，三房均不死 47→45，未治疗 178→180，CAP 5→4，死亡位置 邪颂祭司 1→2。
  证据：`docs/_evidence/monster_stage4_2026-12-17/a2_node/`。
- Run D（会通关 bot 固定 seed=404 实跑整局，真实通关样本硬门禁）：
  - legacy：rooms=25 / max_room=25 / total_turns=222；`PASS Run D 回合常量 = 222`、`SMOKE|RESULT PASS`；
  - node：rooms=28 / max_room=28 / total_turns=289；`PASS Run D 回合常量 = 289`、`SMOKE|RESULT PASS`。

## 8. 双口径 quick + legacy full 121 + 常量重钉

| 口径 | 旧常量 | 新常量 | 首次读数（重钉前） | 重钉后独立读数 |
|---|---|---|---|---|
| legacy | 4240 / 25 / 230 | **4016 / 25 / 222** | quick: `checks=4016 total_checks=4018 fails=2 skipped=13`，Run D 222（红 2 条=常量自身） | standalone `smoke_root`: `checks=4016 total_checks=4018 fails=0 skipped=13`，Run D 222；quick: `SMOKE|RESULT PASS (checks=4016 total_checks=4018 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `ALL GREEN` |
| node | 5892 / 28 / 284 | **5878 / 28 / 289** | standalone `smoke_root`: `checks=5878 total_checks=5880 fails=2 skipped=13`，Run D 289（红 2 条=常量自身） | standalone `smoke_root`: `checks=5878 total_checks=5880 fails=0 skipped=13`，Run D 289；quick `--release`: `SMOKE|RESULT PASS (checks=5878 total_checks=5880 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `ALL GREEN` |

- 常量改动：`tests/smoke_root.gd` 的 `EXPECTED_CHECKS 4240→4016`、`RUN_D_EXPECT_TOTAL_TURNS 230→222`、
  `EXPECTED_CHECKS_NODE 5892→5878`、`RUN_D_EXPECT_TOTAL_TURNS_NODE 284→289`；原因：阶段 4 ACT2/ACT3 精英 8 只
  HP/ATK/甲/机制改变固定种子 bot 战斗轨迹，checks 与 Run D 回合随之变化（无玩法失败）。
- legacy full 121 在代码/测试/常量 HEAD `aea2fd52` 前台单条重跑（隔离 APPDATA，EXIT=0；
  前一版 `7c31cb51` 全量仅暴露 `curriculum_test` 仍断言阶段 3 旧值 3 条，已在 `aea2fd52` 同步并通过）：

```text
[smoke] 步骤 4 原始行：
SMOKE|RESULT PASS (checks=4016 total_checks=4018 fails=0 skipped=13)

最终原始结尾：
[121/121] 事件 UI 契约：选项/支付/禁用原因 / 目标选择 / 取消 / 放弃 / 旧事件 / 键盘鼠标 / 不耗 RNG ...
  ok
[summary] signature out-of-band count (display only, does not affect exit code) ...
[smoke] DEV: 0 (signature out-of-band + structural exceptions)
[logcheck] whitelist scan: only this run's expected step logs, missing log = FAIL ...
LOGCHECK: OK (120 suite logs + 1 assertion steps)
[smoke] recorded last --full: aea2fd52 at 2026-12-17T23:23:39
[smoke] RESULT: ALL GREEN
```

## 9. 提交列表

```text
996b4454 data(monster): 阶段4 ACT2/ACT3 精英口径声明
0e1bbe01 test(monster): 阶段4 ACT2/ACT3 精英机制/三拍/三列/放行 lint 扩展
61907a28 feat(monster): ACT2 深渊咒师 173 HP 与强化攻击 ×1.45
651dab38 feat(monster): ACT2 炎爆群王 260 HP 与 P2 45%/28甲/×0.90
e48bae68 feat(monster): ACT2 深渊咏者 225 HP 28 甲与咏唱重击
114d10fd feat(monster): ACT2 邪颂祭司 270 HP 自损4%与+3毒
1a29586f feat(monster): ACT3 终末庄家 178 HP 反噬3%与收注重击×1.25
e4565f7b feat(monster): ACT3 圣盾守关 190 HP 入场30甲与强化×1.65
111dd304 feat(monster): ACT3 湮灭领主 360 HP/10 ATK 自损6%与成长上限+40%
5fc66d29 feat(monster): ACT3 终焉守望 285 HP/10 ATK 32甲与重击20%穿透
7c31cb51 test(monster): 阶段4 ACT2/ACT3 精英正反例 + W12BAND 重钉 + 常量/反例
aea2fd52 test(monster): 更新 curriculum 阶段4 ACT2 精英断言
docs(monster): 阶段4 ACT2/ACT3 精英回报/证据/交接与台账（本提交）
```

- 每只精英一个提交（房 `.tres` + `w9_elite_gimmick.gd` 对应 trait 分支；无跨只共享改动），可独立回退；
- 阶段定义/测试/重钉/文档分离；未改玩家侧、ACT1 精英、ACT2/ACT3 普通、常规/最终 BOSS。

## 10. 证据索引

- `docs/_evidence/monster_stage4_2026-12-17/report.md`（本文）
- `raw/` 12 个 JSON、`manifest.json`、`baseline_61.json`、`anomalies.json`
- `archive_act2_3_elite_bands.json`
- `negative/1_act3_no_clear_caliber.log`、`2_large_hp_policy.log`、`3_elite_allowlist.log`
- `a2_node/a2_node.md`、`a2_node/survival_results.json`
- 口径/实测：`tests/data/act2_3_elite_stage4_policy.json`、`tests/data/act2_3_elite_stage4_measured.json`
- 工具：`tools/monster_stage4_merge.py`、`tools/monster_stage4_summary.py`
