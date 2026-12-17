# 阶段 5 · ACT1/ACT2/ACT3 常规 BOSS 12 只回报（2026-12-18）

> 范围：仅 ACT1 4 只 + ACT2 5 只 + ACT3 3 只常规 BOSS，共 12 只；普通 36、精英 12、最终 BOSS `hero_shadow`（阶段 6）、玩家侧、BOSS 奖励/信物/主题武器、`run_relics` 单槽规则全部冻结未改。
> 开工 HEAD：`d02c46ae`；代码/测试/常量 HEAD：`09fed40c`。

## 1. 边界与口径

- 口径声明：`tests/data/act1_2_3_boss_stage5_policy.json`（stage=5，scope=`ACT1/ACT2/ACT3 regular bosses only (12)`）。
- 标准口径：标准 S3、真实 110 HP、种子 2001–2020；每只至少 1 个真实 S3 通关样本，不得 100% 死亡；
  无未预告满血一击、无法操作状态、无通关样本为硬失败；A2 只记录不阻塞。
- 方向性读数：目标长度 8–13 回合、真实净损 20–35% 仅作方向记录，不硬卡；BOSS 可难于精英。
- 禁止项均已遵守：无整类乘 HP/ATK；无锁血/复活/伤害上限；未换种子/删样本；未靠大 HP 过长度；
  未给已完成 BOSS 追加第二套补偿机制；未改玩家侧（`git diff d02c46ae..09fed40c -- resources/rooms`
  仅 12 只常规 BOSS 房 + 3 个 ACT3 BOSS 的 gimmick 同步钩子 + 无名虚空动态说明；
  `scripts/battle` 其它文件、`resources/charms`、`resources/weapon_templates`、`tests/data/monster_rule_allowlist.json` entries=[] 未动）。
- 变更全部落 BASE 值：房资源 `hp/atk/armor/gimmick_params` 与对应 BOSS gimmick 分支。

## 2. 12 只旧 → 新数值与机制

| 幕 | 怪物 | HP 旧→新 | ATK 旧→新 | 护甲 旧→新 | 机制变更（正例/反例见 §4） |
|---|---|---|---|---|---|
| ACT1 | 冰封铁瓮 `frozen_urn` | 185→220 | 17→17 | 20→24 | 入场甲 20→24；每 3 拍叠甲 +8→+10（上限 3 层）；P2<50% 冻结 2 列提前 1 拍预告保持 |
| ACT1 | 酸蚀恶鬼 `acid_ghoul` | 204→220 | 14→15 | 10→10 | 10 层爆炸 -30 不变；暴露拍仍攻击保持 |
| ACT1 | 碎裂石像鬼 `brittle_gargoyle` | 289→270 | 25→25 | 8→8 | 石壳反弹/石翼多段固定轮换与击杀一击不反弹保持 |
| ACT1 | 茧居石雕 `cocoon_sentinel` | 185→205 | 15→16 | 45→50 | 闭合回血 6→4；开合拍强制重击保持 |
| ACT2 | 呓语教徒 `whispering_cultist` | 290→300 | 20→20 | 25→25 | 锁后强化 ×1.5→×1.6；其余不变 |
| ACT2 | 迷宫低语者 `maze_whisperer` | 345→330 | 16→18 | 25→25 | 每次干扰后必接攻击；P2 混乱替换注废保持 |
| ACT2 | 躁怒元素使 `manic_elementalist` | 325→325 | 18→8\* | 15→15 | P1 自损 5%→4%；P2 攻击 ×0.85→×0.90；P2 护甲 45 不变 |
| ACT2 | 天平审判官 `scale_inquisitor` | 265→285 | 17→17 | 20→25 | 律法按真实带生成；违逆重击 ×2 只乘一次保持 |
| ACT2 | 无名虚空 `nameless_void` | 280→300 | 18→18 | 20→20 | 封锁拍攻击 ×0.7→×0.8；P1 封护符、P2 护符/技能交替、到期恢复保持；恢复说明改为动态百分比（默认投影仍 70%） |
| ACT3 | 深渊监视者 `abyss_watcher` | 460→480 | 27→7\* | 35→35 | P3 攻击 ×1.3→×1.4；注废上限/预告强制重转/应对拍保持；gimmick 补 P2→P3 顺序同步与 `sync_phase_before_clamp` |
| ACT3 | 碎裂魔王 `shattered_king` | 668→600 | 24→7\* | 20→20 | P2 每回合叠甲 +6→+8（上限 45）；所有阶段切换拍仍攻击；gimmick 补 P2→P3 顺序同步与 `sync_phase_before_clamp` |
| ACT3 | 耻辱审判官 `grand_inquisitor` | 450→430 | 26→7\* | 25→25 | 每层罪业攻击 +8%→+10%；P2 剥盾预告/P3 罪业清零/低血增幅保持；gimmick 补 P2→P3 顺序同步与 `sync_phase_before_clamp` |

\* ATK 必要修复说明：躁怒元素使旧真实 S3 20/20 死亡、满血两拍必死（试测 ATK 9→3 胜、ATK 8→5 胜，最终选 8）；
ACT3 三只旧真实 S3 均 20/20 两拍死，按硬规则「不得 100% 死亡/必须修出通关样本，不得靠加 HP 过长度」下调 ATK 至 7
（探针：ATK 10→1 胜 16 负 3 CAP；ATK 8→2–3 胜；ATK 7→深渊 6 胜 14 负、魔王 6 胜 14 负、审判官 4 胜 16 负，CAP 0）。
未改其余 8 只 ATK，未加 HP 过长度，未加血锁/复活/上限。

## 3. 标准 S3 真实 110 HP 读数（20 场/只，种子 2001–2020）

数据源：`docs/_evidence/monster_stage5_2026-12-18/raw/s3_real_actall.json` → `tests/data/act1_2_3_boss_stage5_measured.json`。
「S3 中位」为 W12BAND 旧口径击杀回合；净损取真实口径 `net_hp_capped_med / net_pct_med`（封顶 110 HP，不用 1M HP `damage_taken` 冒充），
死亡意图只统计 `LOST` 场次。

| 怪物 | S3 旧→新中位（近 ±1%） | 真实净损 中位 HP / % | 真实通关/死亡 旧→新（20 场） | 真实 110 HP 死亡意图 Top | CAP / 结果 |
|---|---|---|---|---|---|
| 冰封铁瓮 | 2.0→3.0（100%） | 38 / 34.55% | 20→20 WON / 0→0 LOST（0%） | — | 0 / 通过 |
| 酸蚀恶鬼 | 2.0→2.0（100%） | 20 / 18.18% | 20→20 WON / 0→0 LOST（0%） | — | 0 / 通过 |
| 碎裂石像鬼 | 2.0→2.0（100%） | 35 / 31.82% | 20→20 WON / 0→0 LOST（0%） | — | 0 / 通过 |
| 茧居石雕 | 3.0→3.0（100%） | 48 / 43.64% | 20→20 WON / 0→0 LOST（0%） | — | 0 / 通过 |
| 呓语教徒 | 7.0→7.0（100%） | 110 / 100.00% | 1→1 WON / 19→19 LOST（95%） | heavy×19 | 0 / 有通关样本 |
| 迷宫低语者 | 7.0→7.0（100%） | 51 / 46.36% | 20→20 WON / 0→0 LOST（0%） | — | 0 / 通过 |
| 躁怒元素使 | 7.0→7.0（100→95%） | 110 / 100.00% | 0→5 WON / 20→15 LOST（100→75%） | heavy×12、attack×3 | 0 / 有通关样本 |
| 天平审判官 | 8.0→8.0（100%） | 110 / 100.00% | 5→5 WON / 15→15 LOST（75%） | heavy×15 | 0 / 有通关样本 |
| 无名虚空 | 7.0→7.0（100%） | 110 / 100.00% | 5→5 WON / 15→15 LOST（75%） | heavy×15 | 0 / 有通关样本 |
| 深渊监视者 | 13.0→13.0（95%） | 110 / 100.00% | 0→6 WON / 20→14 LOST（100→70%） | attack×14 | 0 / 有通关样本 |
| 碎裂魔王 | 10.0→10.0（100%） | 110 / 100.00% | 0→6 WON / 20→14 LOST（100→70%） | heavy×14 | 0 / 有通关样本 |
| 耻辱审判官 | 12.0→12.0（100%） | 110 / 100.00% | 0→4 WON / 20→16 LOST（100→80%） | heavy×16 | 0 / 有通关样本 |

- 12/12 均有至少 1 个真实 S3 110 HP 通关样本，无 100% 死亡（最高死亡 呓语教徒 95%，通关 1 场）；无 120 拍 CAP；无无法操作；均非未预告满血一击。
- 真实回合中位（S3）：3 / 2 / 2 / 3 / 5 / 7 / 12 / 6 / 6 / 11 / 9 / 8；目标 8–13 只作方向记录。
- 真实净损方向：冰封铁瓮 34.55%、碎裂石像鬼 31.82% 在 20–35% 方向带内；酸蚀恶鬼 18.18% 略低于方向带；
  茧居石雕 43.64%、迷宫低语者 46.36% 高于方向带；其余 7 只封顶 100%（BOSS 可难于精英，方向性不硬卡，只记录）；
  未用 1M HP `damage_taken` 冒充净损。
- 单拍最高重击（含强化/穿透，真实 110 HP 下 node ria 有效值）：铁瓮 42、恶鬼 36、石像鬼 60、石雕 38、
  教徒 106、迷宫 45、躁怒 52、天平 56、虚空 60、深渊 45、魔王 37、审判官 64，均 < 110 HP，无未预告满血一击。
- 三拍/三列/血锁：12 只常规 BOSS 每 3 拍至少 1 拍完整直接攻击；不存在三列同时不可操作或锁血下限（`hp_floor=-1`，常规 BOSS 可被击杀）；
  由新测试 C 组与 `smoke_lint` 双重覆盖。

## 4. 机制正例 / 主动反制反例证据

新增测试（`tests/act1_boss_mechanic_test.tscn` / `tests/act2_boss_mechanic_test.tscn` / `tests/act3_boss_mechanic_test.tscn`，A 口径 + B 逐只正反例 + C 规则 + E 切换拍 + S 跨阶段同步）：

- ACT1（`ACT1BOSS|RESULT PASS (checks=138 fails=0)`）：
  - 铁瓮正例：入场甲 24、加压拍 +10 甲并冻 1 列、熔铸间隙、P2<50% 冻结 2 列提前预告；反例/反制：破甲解冻取消强化重击。
  - 恶鬼正例：10 层爆炸 -30、暴露拍仍攻击；反制：净化/控层。
  - 石像鬼正例：石壳反弹 cap5、石翼多段固定轮换；反例：击杀一击不反弹。
  - 石雕正例：入场甲 50、闭合回血 4、开合拍强制重击；反例：破甲后重击回基准、回血不超上限。
- ACT2（`ACT2BOSS|RESULT PASS (checks=188 fails=0)`）：
  - 教徒正例：锁列+注废→锁后强化 ×1.6；反例：净化不取消强化、恢复拍不追加干扰。
  - 迷宫正例：每次干扰后必接攻击；P2 混乱替换注废；反例：P2 不加注废。
  - 躁怒正例：P1 自损 4% 不致死、P2 攻击 ×0.90、P2 护甲 45；反例：阈值边界与破甲不复活。
  - 天平正例：护甲 25、律法按真实带生成、违逆重击 ×2 只乘一次；反例：非违逆不吃双倍、P2 剥盾预告。
  - 虚空正例：封锁拍攻击 ×0.8、P1 封护符、P2 护符/技能交替、到期恢复、恢复说明动态百分比；反例：到期自动解封、不永久封锁。
- ACT3（`ACT3BOSS|RESULT PASS (checks=182 fails=0)`）：
  - 深渊：首拍注废列公开、P2≤66% 甲 40、P2 第 3 拍预告→下拍强制重转→恢复拍、P3≤33% 甲 45 攻击 ×1.4、注废上限 24、净化 24→17 每房 1 次、P3 四拍全直接。
  - 魔王：P1 A A H、P2≤66% 切冰 ×0.9、僵直首拍不叠甲、后续叠甲 +8（上限 45）、P3≤33% 切毒 ×1.0、P3 僵直首拍不挂毒、后续 +2 毒。
  - 审判官：P1 无罪 ×1.0、空转/重复符号记罪、2 层罪业 ×1.20（+10%/层）、A H A 重击预告值真实、P2 剥盾预告、P3 罪业清零与低血增幅。
  - E 组：三只 BOSS 的 P2/P3 阈值切换拍仍为直接攻击且不改本拍已公布意图。
  - S 组跨阶段同步（直击/穿透/DoT 在最早扣血点同步 P2→P3，一击跨两阈值不跳过 P3、不出现跨阶段 DoT 无效；常规 BOSS 无血锁可致死 HP 0）：
    深渊穿透一击跨 66%/33% 同拍进入 P2→P3（护甲 45、攻击 ×1.4）；灼烧 DoT 跨两阈值 P2→P3（HP 2）；
    魔王直击跨两阈值 P2→P3（最终人格毒、攻击 ×1.0）；灼烧 DoT P2→P3（HP 4）；
    审判官穿透跨两阈值 P2→P3（罪业清零、攻击 ×1.0）；灼烧 DoT P2→P3（HP 2）。
- A 组奖励/信物不变：每只 BOSS 的 `boss_relic_path` 与期望一致且可加载、`boss_reward_weapons` 武器池与阶段 4 一致；
  `monster_rule_allowlist.json` 中 12 只 BOSS 豁免 = 0（entries 仍为空）；每只 base HP ≤ `hp_limits` 且单拍最高重击 < 110。
- 既有测试同步重钉并通过：
  - `tests/w10_boss_mechanic_test.tscn`：`W10M|RESULT PASS (checks=348 fails=0)`；
  - `tests/w11_boss_act3_test.tscn`：`W11M|RESULT PASS (checks=137 fails=0)`；
  - `tests/boss_rhythm_test.tscn`：PASSED 179 / FAILED 0；
  - `tests/w12_band_contract_test.tscn`：`W12BAND|RESULT PASS (checks=1328 fails=0)`；
  - `tests/curriculum_test.tscn`：PASSED 217 / FAILED 0；
  - `tests/boss_ceremony_flow_test.tscn`：`BOSSCEREMONYFLOW|RESULT PASS (checks=0 fails=0 mode=佩戴)`；
  - `tests/boss_relic_ceremony_contract_test.tscn`：`BOSSCEREMONY|RESULT PASS (checks=51 fails=0)`；
  - `tests/t3k_intent_profile_test.tscn`：`T3K|RESULT PASS (checks=27 fails=0)`，快照重钉 `d3abeceb...1b8a`→`f1e6ca8f68c41d6dd46e2894d0d8bf1cacb50e335a549afa277f15bb60fb3359`
    （rooms 61 / archetypes 21 / probes 75 / chars 28348；两次独立进程一致）；
  - `tests/smoke_lint.gd`：PASSED 1662 / FAILED 0（阶段 5 清空 allowlist，entries=[]）。

## 5. W12BAND · ACT1/ACT2/ACT3 常规 BOSS 重钉与归档

- 活跃唯一数据：`tests/data/monster_band_final.json`（stage=`stage5_boss_reband`，
  `reband_scope=ACT1/ACT2/ACT3 regular bosses only (2026-12-18)`，`stage5_evidence=docs/_evidence/monster_stage5_2026-12-18/`，
  `stage4_evidence` 保留；12 只 scope 行 `measure_source=stage5 god+real s3 seeds 2001-2020`）+ `tests/data/monster_band_exceptions.json`。
- 旧 ACT1/ACT2/ACT3 常规 BOSS 行/带/cells/例外只读归档：
  `docs/_evidence/monster_stage5_2026-12-18/archive_boss_bands.json`，不并行生效；
  `tools/monster_stage5_merge.py` 硬断言其余 49 行（普通 36 / 精英 12 / 最终 BOSS 1，忽略 builds/measure_source 展示字段）
  与所有非 BOSS 带/cells/例外逐字段不变，`STAGE5MERGE|RESULT PASS`。
- 6 构筑 × god/real 12 raw：5840 对，`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0` PASS；
  `manifest.json` 61 PASS（`MONSTERMANIFEST|RESULT PASS (total=61 normal=36 elite=12 boss=12 final=1 fails=0)`）；
  `baseline_61.json` / `anomalies.json`（48 条，与阶段 4 异常条目集合一致）已重生成。

| 幕 | 类型 | 旧带（中位，覆盖） | 新带（中位，覆盖） | 宽 | 每只 ±1 覆盖≥50% |
|---|---|---|---|---|---|
| 1 | boss | 1–3（2.0，100%） | **1–3（2.0，100%）** | 2 | 4/4 全部 100% |
| 2 | boss | 6–8（7.0，100%） | **6–8（7.0，100%）** | 2 | 5/5 全部 ≥95%（躁怒 95%，其余 100%） |
| 3 | boss | 10–13（12.0，100%） | **10–13（12.0，100%）** | 3 | 3/3 全部 ≥95%（深渊 95%，其余 100%） |

- 说明：按阶段 5 新 raw 用 `tools/monster_stage0_report.py` 重新计算后，三个幕的 BOSS 带宽/中心/覆盖保持不变
  （S3 击杀中位整体未漂移），但 12 只 BOSS 行数值/真实读数/cells 已全部重测并写回；
  cells 变化：ACT2 boss output ±1 覆盖 100%→97.5%（躁怒元素使单个种子 10 回合），其余 cells 同旧；
  12 只常规 BOSS 全部落带、无 BOSS 例外；活跃例外仍 2 条非 BOSS（余烬傀儡、圣盾守关，字段原样保留）；
  旧 BOSS 例外归档为空。

## 6. 四条反例（均先红后还原）

日志：`docs/_evidence/monster_stage5_2026-12-18/negative/`

1. `1_no_clear_caliber.log`：把 ACT1 冰封铁瓮读数改为真实 S3 死亡 100%/通关 0 →
   `ACT1BOSS|RESULT FAIL (checks=138 fails=2)`：`FAIL A 冰封铁瓮 真实 S3 110 HP 有通关样本（死亡 100.0% / 通关 0）`、
   `FAIL A 冰封铁瓮 真实 S3 20 场样本齐全且非全灭`；
2. `2_large_hp_policy.log`：把 ACT1 酸蚀恶鬼读数 HP 改为 99999（试图大 HP 过线）→
   `ACT1BOSS|RESULT FAIL (checks=138 fails=2)`：`FAIL A 酸蚀恶鬼 读数与房资源 HP/ATK/甲一致（99999/15/10）`、
   `FAIL A 酸蚀恶鬼 不得靠大 HP 越线（base=220 ≤ limit=220）`；
3. `3_cross_phase_sync_mechanism.log`：把 ACT3 三只 BOSS gimmick 暂时还原为阶段 5 之前（缺 P2→P3 顺序同步/`sync_phase_before_clamp`）→
   `ACT3BOSS|RESULT FAIL (checks=182 fails=6)`：深渊/魔王/审判官各 `S ... 穿透一击跨 66%/33% 同拍进入 P2→P3` 与
   `S ... 跨阶段 DoT 生效：灼烧跨两阈值同拍进入 P2→P3` 共 6 条机制 FAIL；
4. `4_boss_reward_relic_invariant.log`：临时改写冰封铁瓮房资源 `boss_relic_path` 与 `boss_reward_weapons`（破坏「Boss 奖励/信物不变」约束）→
   `ACT1BOSS|RESULT FAIL (checks=138 fails=2)`：`FAIL A 冰封铁瓮 BOSS 信物不变（res://resources/charms/venom_gland_relic.tres）`、
   `FAIL A 冰封铁瓮 BOSS 奖励武器池不变`。
   四条测试后 `act1_2_3_boss_stage5_measured.json`、3 个 gimmick 脚本、`frozen_urn.tres` 均逐字节还原
   （`cmp`/`git diff` 无残留）。

## 7. 全量双口径夹具与 A2 / Run D

- 阶段 0 双口径夹具重跑 61 配置：6 构筑 × god/real 12 个 raw JSON，5840 对；
  `tools/monster_stage0_verify.py`：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0` PASS；
  `manifest.json` 61 PASS；`baseline_61.json` / `anomalies.json`（48 条）已重生成；阶段 5 作用域只替换 12 只常规 BOSS 行。
- A2 含成长存活（node，20 种子 × 3 幕，真实 110 HP，`--hp=110`，一次进程；只记录不阻塞）：
  合计死亡 58/60、A 0/60、B 23/300（7.7%）、ACT1/2/3 B=23/100、0/100、0/100、
  三房均不死 45/300、三房均未治疗 180/300、CAP 4、ACT2/ACT3 死亡 20/20；
  与阶段 4 聚合读数一致（仅 3 行单房数值变化：茧居石雕 2 行、冰封铁瓮 1 行，不改变聚合与死亡位置 Top）。
  证据：`docs/_evidence/monster_stage5_2026-12-18/a2_node/`。
- Run D（会通关 bot 固定 seed=404 实跑整局，真实通关样本硬门禁）：
  - legacy：rooms=25 / max_room=25 / total_turns=225；`PASS Run D 回合常量 = 225`、`SMOKE|RESULT PASS`；
  - node：rooms=28 / max_room=28 / total_turns=271；`PASS Run D 回合常量 = 271`、`SMOKE|RESULT PASS`。

## 8. 双口径 quick + legacy full 121 + 常量重钉

| 口径 | 旧常量 | 新常量 | 首次读数（重钉前） | 重钉后独立读数 |
|---|---|---|---|---|
| legacy | 4016 / 25 / 222 | **4128 / 25 / 225** | standalone `smoke_root`: `checks=4128 total_checks=4130 fails=2 skipped=13`，Run D 225（红 2 条=常量自身+Run D 回合） | standalone ×2 独立进程均为 `SMOKE|RESULT PASS (checks=4128 total_checks=4130 fails=0 skipped=13)`，Run D 225 |
| node | 5878 / 28 / 289 | **5885 / 28 / 271** | standalone `smoke_root`: `checks=5885 total_checks=5887 fails=2 skipped=13`，Run D 271 | standalone ×2 独立进程均为 `SMOKE|RESULT PASS (checks=5885 total_checks=5887 fails=0 skipped=13)`，Run D 271 |

- 常量改动：`tests/smoke_root.gd` 的 `EXPECTED_CHECKS 4016→4128`、`RUN_D_EXPECT_TOTAL_TURNS 222→225`、
  `EXPECTED_CHECKS_NODE 5878→5885`、`RUN_D_EXPECT_TOTAL_TURNS_NODE 289→271`；原因：阶段 5 12 只常规 BOSS
  HP/ATK/甲/机制改变固定种子 bot 战斗轨迹（无玩法失败）。
- 双口径 quick（隔离 APPDATA/TEMP）：
- 双口径 quick（隔离 APPDATA/TEMP，均 EXIT=0）：
  - legacy `--quick`：`SMOKE|RESULT PASS (checks=4128 total_checks=4130 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  - node `--quick --release`：`SMOKE|RESULT PASS (checks=5885 total_checks=5887 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`。
- legacy full 121 在代码/测试/常量 HEAD `09fed40c` 单条运行（隔离 APPDATA/TEMP）：
- legacy full 121 在代码/测试/常量 HEAD `09fed40c` 单条运行（隔离 APPDATA/TEMP，EXIT=0，2026-12-18T02:26:02）：
  步骤 4 `SMOKE|RESULT PASS (checks=4128 total_checks=4130 fails=0 skipped=13)`；
  `LOGCHECK: OK (120 suite logs + 1 assertion steps)`；
  `[smoke] recorded last --full: 09fed40c at 2026-12-18T02:26:02`；`[smoke] RESULT: ALL GREEN`；无失败套件。

## 9. 提交列表

```text
d02c46ae docs(monster): 阶段4 ACT2/ACT3 精英回报、证据与交接/台账（开工 HEAD）
791d90f7 data(monster): 阶段5 常规 BOSS 12 口径声明
90dcc53a test(monster): 阶段5 BOSS 机制/阶段/规则扩展
6aeb9d93 feat(monster): 冰封铁瓮 HP220/甲24/加压叠甲+10
a464fbf4 feat(monster): 酸蚀恶鬼 HP220/ATK15
c4e452c9 feat(monster): 碎裂石像鬼 HP270
26e365b5 feat(monster): 茧居石雕 HP205/ATK16/甲50/回血4
500e6a55 feat(monster): 呓语教徒 HP300/锁后强化×1.6
101b8272 feat(monster): 迷宫低语者 HP330/ATK18
94f0b177 feat(monster): 躁怒元素使 自损4%/P2×0.90/ATK8
489a52f0 feat(monster): 天平审判官 HP285/甲25
9ae4240e feat(monster): 无名虚空 HP300/封锁拍×0.8/恢复说明动态百分比
ee5032b8 feat(monster): 深渊监视者 HP480/P3×1.4/ATK7/跨P2→P3同步
0f49de01 feat(monster): 碎裂魔王 HP600/P2叠甲+8/ATK7/跨P2→P3同步
9ca15ad5 feat(monster): 耻辱审判官 HP430/罪业+10%/ATK7/跨P2→P3同步
09fed40c test(monster): 阶段5 常规 BOSS 正反例 + W12BAND BOSS 重钉 + 常量/反例
docs(monster): 阶段5 常规 BOSS 回报、证据与交接/台账（本提交）
```

- 每只 BOSS 一个提交（房 `.tres` + 对应 gimmick/说明；无跨只共享改动），可独立回退；
- 阶段定义/测试/重钉/文档分离；未改普通、精英、最终 BOSS、玩家侧、BOSS 奖励/信物/主题武器、单槽规则。

## 10. 证据索引

- `docs/_evidence/monster_stage5_2026-12-18/report.md`（本文）
- `raw/` 12 个 JSON、`manifest.json`、`baseline_61.json`、`anomalies.json`
- `archive_boss_bands.json`
- `negative/1_no_clear_caliber.log`、`2_large_hp_policy.log`、`3_cross_phase_sync_mechanism.log`、`4_boss_reward_relic_invariant.log`
- `a2_node/a2_node.md`、`a2_node/survival_results.json`
- 口径/实测：`tests/data/act1_2_3_boss_stage5_policy.json`、`tests/data/act1_2_3_boss_stage5_measured.json`
- 工具：`tools/monster_stage5_merge.py`、`tools/monster_stage5_summary.py`
