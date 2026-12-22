# 阶段 9B · B 目标平衡调值收口回报（2026-12-23）

> 范围：按用户裁决 `target_option=B`（温和提升）、`a2_target=否`（A2 只记录）、`keep_final_boss_0_21=是`，只调 12 只目标怪物的**怪物侧** `gimmick_params`（及同步 `mechanic_summary`）；不改玩家侧、`ria`、商店/遗物/奖励/装备/房间/Draft/治疗/护盾，不改 `0.21`、P3 放下武器、三路和解与 1 HP 钳制，不改基础 HP/ATK/护甲，不改非目标 49 只与 ACT1/2/3 普通怪/ACT1 精英。
> 开工 HEAD：`129f28f5`（阶段 9A 收口）；政策提交 `4052e6f9`；12 只怪物提交后；代码/测试/常量 HEAD：`d93ad94b`；收口 docs 提交在其后。分支 `master`。
> 所有数字来自阶段 9 干净探针唯一 raw、活跃 `tests/data/monster_band_final.json`、实测门禁日志与归档快照。

## 1. 结论与政策验收

- 政策文件 `tests/data/stage9_b_policy.json`：`selected_option=B`、`a2_target=false`、`keep_final_boss_0_21=true`；B 参考上限 50/40/45/60 仅作参考，验收线为 `target_lower_bounds`（ACT2 普通/精英/ACT1 全段保持 100%、ACT2 精英 ≥90%、ACT2 boss ≥45%、ACT3 精英 ≥30%、ACT3 boss ≥35%、最终 BOSS ≥50%）。
- 真实 S3 110 HP、种子 2001–2020 段位通关率（目标与非目标）：

| 段位 | 阶段 7 基线 | 阶段 9B 实测 | 政策下限 | 结果 |
|---|---:|---:|---:|---|
| ACT1 normal / elite / boss | 100% / 100% / 100% | 320/320、80/80、80/80 = 100% | 100% | 达标（不回归） |
| ACT2 normal | 100% | 320/320 = 100% | 100% | 达标（不回归） |
| ACT2 elite | 74/80 = 92.50% | 74/80 = 92.50% | 90% | 达标（不回归） |
| ACT2 boss | 39/100 = 39.00% | 54/100 = 54.00% | 45% | 达标（+15.00pp） |
| ACT3 normal | 100% | 320/320 = 100% | 100% | 达标（不回归） |
| ACT3 elite | 13/80 = 16.25% | 28/80 = 35.00% | 30% | 达标（+18.75pp） |
| ACT3 boss | 15/60 = 25.00% | 28/60 = 46.67% | 35% | 达标（+21.67pp） |
| final boss | 9/20 = 45.00% | 11/20 = 55.00% | 50% | 达标（+10.00pp） |

- 12 只目标怪物真实 S3 通关/死亡/净损与旧口径落带（旧 → 新）：

| config_id | 名称 | 幕/类型 | 真实通关% | 真实死亡% | 净损封顶中位 | 旧口径中位(旧→新) | 落带 |
|---|---|---|---:|---:|---:|---|---|
| `whispering_cultist` | 呓语教徒 | 2 boss | 20.0 → 20.0 | 80.0 → 80.0 | 110 → 110 | 7→7 | 达标→达标 |
| `manic_elementalist` | 躁怒元素使 | 2 boss | 25.0 → 100.0 | 75.0 → 0.0 | 110 → 72 | 7→7 | 达标→达标 |
| `nameless_void` | 无名虚空 | 2 boss | 25.0 → 25.0 | 75.0 → 75.0 | 110 → 110 | 7→7 | 达标→达标 |
| `scale_inquisitor` | 天平审判官 | 2 boss | 25.0 → 25.0 | 75.0 → 75.0 | 110 → 110 | 8→8 | 达标→达标 |
| `a3_elite_trickster_dark` | 终末庄家 | 3 elite | 5.0 → 35.0 | 95.0 → 65.0 | 110 → 110 | 13.5→14 | 达标→例外 |
| `a3_elite_warden_light` | 圣盾守关 | 3 elite | 20.0 → 35.0 | 80.0 → 65.0 | 110 → 110 | 16→16 | 例外→例外 |
| `annihilation_lord` | 湮灭领主 | 3 elite | 25.0 → 55.0 | 75.0 → 45.0 | 110 → 67.5 | 11→8 | 达标→达标 |
| `final_watcher` | 终焉守望 | 3 elite | 15.0 → 15.0 | 85.0 → 85.0 | 110 → 110 | 11→11 | 达标→达标 |
| `grand_inquisitor` | 耻辱审判官 | 3 boss | 20.0 → 25.0 | 80.0 → 75.0 | 110 → 110 | 12→12 | 达标→达标 |
| `shattered_king` | 碎裂魔王 | 3 boss | 25.0 → 100.0 | 75.0 → 0.0 | 110 → 72 | 10→10 | 达标→达标 |
| `abyss_watcher` | 深渊监视者 | 3 boss | 30.0 → 15.0 | 70.0 → 85.0 | 110 → 110 | 13→13 | 达标→达标 |
| `hero_shadow` | 勇者的阴影 | 3 boss(final) | 45.0 → 55.0 | 55.0 → 45.0 | 110 → 107 | 15→15 | 只记录（不设硬带） |

- 12 只真实通关种子（2001–2020，各 20 场）：呓语教徒 4 `[2002,2005,2009,2017]`；躁怒元素使 20 全部；无名虚空 5 `[2002,2005,2008,2012,2017]`；天平审判官 5 同上；终末庄家 7 `[2002,2005,2008,2013,2014,2015,2017]`；圣盾守关 7 同上；湮灭领主 11 `[2002,2003,2005,2007,2009,2010,2011,2013,2014,2015,2017]`；终焉守望 3 `[2002,2005,2017]`；耻辱审判官 5 `[2002,2005,2008,2012,2017]`；碎裂魔王 20 全部；深渊监视者 3 `[2008,2014,2015]`；勇者的阴影 11 `[2002,2003,2005,2007,2008,2010,2011,2013,2017,2018,2020]`（全部 `WON_PEACE` 且进 P3）。
- 固定种子、样本不删不改：S3/S4 种子取 2001–2020，其余构筑 3001–3010；60 场段位样本完整（1460/1460 S3 real、1460/1460 S3 god；12 raw 合计 11680 行）。

## 2. 12 只怪物最终改动（一怪一提交，独立可 revert）

全部仅改 `resources/rooms/<id>.tres` 的 `gimmick_params`（及同步 `mechanic_summary`）；`scripts/`、玩家侧、基础 HP/ATK/护甲、非目标 49 只零改动（`git diff --stat 129f28f5..HEAD -- scripts` 为空；`resources/` 仅 12 个目标房间 22+/22-）。

| 提交 | config_id | 最终 `gimmick_params` 变化（旧 → 新） |
|---|---|---|
| `076d0df9` | `whispering_cultist` | `attack_mult` 1.6→1.45（其余不变） |
| `12f61479` | `manic_elementalist` | `manic_atk_mult` 2.0→1.74、`depressed_atk_mult` 0.90→0.86 |
| `17587401` | `nameless_void` | `p2_atk_mult` 0.85→0.82 |
| `abc7294a` | `scale_inquisitor` | `rule_punish_mult` 2.0→1.9 |
| `6a37add7` | `a3_elite_trickster_dark` | `backlash_pct` 0.03→0.015、`heavy_mult` 1.25→0.8 |
| `4cb925af` | `a3_elite_warden_light` | `boost` 1.65→1.05 |
| `1b269a14` | `annihilation_lord` | `self_pct` 0.06→0.2、`weak_mult` 0.8→0.5、`heavy_step` 0.1→0.01、`heavy_cap` 0.4→0.05 |
| `e148f9ac` | `final_watcher` | `heavy_pierce_pct` 0.2→0.1 |
| `3730367e` | `grand_inquisitor` | `sin_atk_per` 0.10→0.09、`phase3_atk_mult` 1.0→0.95、`low_hp_mult` 2.0→1.7 |
| `b8ec9efe` | `shattered_king` | `anger_atk_mult` 1.15→0.9、`fear_atk_mult` 0.9→0.85、`fear_armor_step` 8→6、`fear_armor_cap` 45→36 |
| `622dd001` | `abyss_watcher` | `low_hp_bonus` 0.3→0.15、`max_trash` 24→20、`phase2_trash_mult` 1.5→1.3、`phase3_trash_mult` 2.0→1.6、`phase3_atk_mult` 1.4→1.05（`base_ratio` 保持 0.10） |
| `95388a08` | `hero_shadow` | `mirror_base_per` 0.05→0.008（0.21/P3/三路和解/1HP 钳制不变） |

机制身份与可读意图保持：不新增第二补偿机制、不把大血量/护甲当拖中位杠杆；每只改动均有对应机制契约测试更新（见 §6）。

## 3. 阶段 9 唯一 raw 与测量口径

- 使用阶段 7 干净探针 `tools/monster_baseline_probe.tscn` 重测 12 个 build（6 构筑 `s3/s4/initial/burst/defense/floor` × `god/real`）；每个 build 独立进程 + 独立 APPDATA/LOCALAPPDATA/TEMP，带 `--manifest=res://docs/_evidence/monster_stage9_2026-12-23/manifest.json` 与 `--build=<b> --god=<0|1>`。
- 产出 `docs/_evidence/monster_stage9_2026-12-23/raw/` 12 JSON：S3/S4 各 1460 行、其余各 730 行，共 11680 行；所有日志 `MATRIX|RESULT PASS`（12/12），0 `SCRIPT ERROR` / 0 `Parse Error`；12 文件合计 54 条 `ERROR: INTERF|禁搭违规`（只报不拦、与阶段 7 同为既有只读现象）。
- manifest 由当前 61 房间重生成：`MONSTERMANIFEST|RESULT PASS (total=61 normal=36 elite=12 boss=12 final=1 fails=0)`；元数据 `stage="stage9_b_closeout"`、`date="2026-12-23"`、`stage9_note="stage7 manifest regenerated from current rooms after stage9 B gimmick_params/mechanic_summary tuning; base HP/ATK/armor unchanged"`。
- 旧阶段 7 raw 只读归档：`archive_stage7_raw/` 12 JSON（与阶段 7 raw 逐文件 SHA256 一致，`SHA256SUMS.txt` 约束 12/12 通过）；旧活跃数据/例外快照 `archive_stage7_active.json`。
- `tools/monster_stage0_verify.py`：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0` PASS（`logs/stage0_verify.log`）；`tools/monster_stage0_report.py`：`STAGE0|RESULT PASS`（`logs/stage0_report.log`）。

## 4. 唯一活跃数据一致性（61 行 / 带 / cells / 例外）

- `tests/data/monster_band_final.json`：`stage="stage9_b_closeout"`；61 行全部 `measure_source="stage9 god+real s3 seeds 2001-2020"`；`active_raw="docs/_evidence/monster_stage9_2026-12-23/raw"`；`stage9_evidence="docs/_evidence/monster_stage9_2026-12-23/"`；`stage7_evidence` 保留。
- `tools/monster_stage9_merge.py`（`logs/stage9_merge.log`）：`rows=61|row_sources=61|rows_changed(excl_source)=12|target_changed=12|non_target_changed=0`；12 行全部为目标怪物，非目标 49 行除 `measure_source` 外与阶段 7 归档逐字段一致；基础 HP/ATK/甲 61/61 与归档一致；`STAGE9MERGE|RESULT PASS`。差异明细见 `stage7_to_stage9_diff.json`。
- 带变化仅 1 处：elite act3 `8–11`（med=11.0，coverage=50.0%，cap=80%）← 旧 `11–14`（med=11.0，coverage=75.0%，cap=80%）。其余 8 条带不变（normal 1–4/2–4/3–6；elite 1–3/4–6；boss 1–3/6–8/10–13）。
- 21 cells 中 5 个更新：
  - act2 boss output：`real_death_pct 75.0→37.5`、`real_net_hp_med 110→72`、`real_net_pct_med 100→65.45`、`real_turn_med 7.5→7.0`；
  - act3 boss operation：`near_pct 97.5→92.5`、`real_death_pct 75.0→80.0`；
  - act3 boss output：`real_death_pct 75.0→0.0`、`real_net_hp_med 110→72`、`real_net_pct_med 100→65.45`、`real_turn_med 11.0→10.0`；
  - act3 elite operation：`near_pct 97.5→57.5`、`real_death_pct 90.0→75.0`、`turn_p75 13.25→14.0`；
  - act3 elite output：`near_pct 57.5→45.0`、`real_death_pct 77.5→55.0`、`real_turn_med 7.0→8.0`、`softrage_pct 100.0→50.0`、`turn_med 12.0→10.5`、`turn_min 9→6`、`turn_p25 11.0→8.0`。
  - ACT1 cells 全部不变（merge 断言）。
- 例外 3 条（活跃 `tests/data/monster_band_exceptions.json`，`class="未落带（阶段 9 实测）"`）：余烬傀儡（±1 覆盖 75.0% < 80.0%，数值不变）；圣盾守关（中位 16.0 > 上限 11；±1 覆盖 0.0% < 80.0%）；终末庄家（新增：中位 14.0 > 上限 11；±1 覆盖 15.0% < 80.0%，hp_eff_max 865）。最终 BOSS `hero_shadow` 只记录不设硬带。
- `tools/monster_stage9_verify.py`：`STAGE9VERIFY|checks=721 fails=0|rows=61|all_clear=True|not_100_death=True|no_s3_real_cap=True|hero=11/20,9 death,0 cap|act3_elite=[3, 11]|act3_boss=[3, 20]` / `STAGE9VERIFY|RESULT PASS`（`logs/stage9_verify.log`）；用阶段 9 raw 现场重算 `monster_stage0_report.py` 逐字段核对 61 行/bands/cells/例外完全一致；`KNOWN_DRIFT` 不保留（`tools/` 检索 0 处）。
- `tools/monster_stage6_summary.py` 已用阶段 9 raw 重生成 `tests/data/final_boss_stage6_measured.json`：最终 BOSS 20 场，11 胜 9 负 0 CAP，`win_med=16.0 all_med=15.0 max=20 net_capped_med=107.0`（`logs/stage6_summary.log`）；最终 BOSS 验收：种子 2001–2020 齐全、通关全 `WON_PEACE` 且全部进入 P3、有效 3033/69、entry_hp=hp_max。

## 5. 61 只最终验收与 KNOWN_DRIFT 清零

- 61/61 在真实 S3 110 HP 均有通关样本、非 100% 死亡、双口径无 CAP；常规 BOSS 12/12 真实 S3 可直接击杀（存在 `WON` 样本）且无 CAP。
- 最终 BOSS：11/20 通关（55%），9 死亡，0 CAP；全部 `WON_PEACE` 且 `_phase3=true`；`death_intent` top = heavy 6 / attack 3；seed 2001 `LOST turns=12 net=110 attack`；通关回合中位 16.0、全体回合中位 15.0、净损中位 107.0（详见 `acceptance_summary.json`）。
- 旧 `KNOWN_DRIFT` 保留路径未沿用：merge/verify 对非目标 49 行直接断言全字段一致，不设漂移白名单；旧活跃数据整体只读归档。
- 完整 61 行实测表见 `final_61_table.md`、`acceptance_summary.json`、`baseline_61.json`、本报告附录 A。

## 6. W12BAND 契约、定向测试与负例

- 定向 `tests/w12_band_contract_test.gd`：`W12BAND|RESULT PASS (checks=1441 fails=0)`（`logs/targeted/w12_band_contract_test.log`；隔离 APPDATA/TEMP、最终数据/房间/raw）。覆盖：阶段 9 数据元数据/唯一 raw、61 行重算一致、带结构、例外、9B 政策断言（段位通关率 ≥ lower bounds、0.21/A2 仅记录）、scope 769 不可变文件哈希 + 12 目标房间仅 `gimmick_params/mechanic_summary` 可改、非目标 49 行/基础 HP/ATK/甲与阶段 7 归档一致、HP 过线策略上限（含 hero_shadow ≤535）、锁定项（0.21/P3 放下武器/三路和解/1HP 钳制/最终 BOSS 参数）。
- 12 只机制/契约测试同步更新并通过（隔离 APPDATA/TEMP；日志 `logs/targeted/`）：
  - `act2_boss_mechanic_test`：`ACT2BOSS|RESULT PASS (checks=188 fails=0)`；
  - `act3_boss_mechanic_test`：`ACT3BOSS|RESULT PASS (checks=182 fails=0)`（日志另含测试内预置 invalid-path 的 2 条 `SCRIPT ERROR`，不影响结果）；
  - `act3_elite_mechanic_test`：`ACT3ELITE|RESULT PASS (checks=117 fails=0)`；
  - `boss_rhythm_test`：`PASSED 182 / FAILED 0`；
  - `elite_combo_test`：`PASSED 149 / FAILED 0`；
  - `w9_elite_mechanic_test`：`W9M|RESULT PASS (checks=277 fails=0)`；
  - `w10_boss_mechanic_test`：`W10M|RESULT PASS (checks=348 fails=0)`；
  - `w11_boss_act3_test`：`W11M|RESULT PASS (checks=137 fails=0)`；
  - `enemy_bugfix_contract_test`（C10 天平审判官违逆重击 17×1.9→32）：`BUGFIX|RESULT PASS (checks=50 fails=0)`；
  - `t3k_intent_profile_test`：`T3K|RESULT PASS (checks=27 fails=0)`，快照 `e3ec50fafef260e1b628d55b0cf528075af336f4a693b61faeea61bbd63191c3`（两次独立进程读数一致；rooms 61 / archetypes 21 / probes 75 / chars 28357）。
  - 额外定向：`w11_final_boss_test` `W11F|RESULT PASS (checks=244 fails=0)`、`p0_final_lethal_intercept_test` `P0FINAL|RESULT PASS (checks=61 fails=0)`、`stage6_flow_test` `STAGE6|RESULT PASS (checks=43 fails=0)`、`t0_lethal_clamp_test` `LETHALCLAMP|RESULT PASS (checks=5 fails=0)`、`counterplay_test` `COUNTER|RESULT PASS (checks=166 fails=0)`、`w11b_f6_acceptance_test`（legacy 环境，155s）`F6A|RESULT PASS (checks=35 fails=0)`。
- 负例门禁（`negative_cases.json`，日志 `logs/negative/`；全部真实写入变异→W12 红→逐字节恢复→最终恢复绿 `W12BAND|RESULT PASS (checks=1441 fails=0)`）：
  1. `policy_below_bound`：策略临时把 act2_boss 下限提到 60（高于实测 54%）→ `W12BAND|RESULT FAIL (checks=1441 fails=2)`，命中 `9B 政策段位 act2_boss 通关率`/`>= 下限 60.0%`；
  2. `scope_non_target_room`（改 `maze_whisperer.tres` hp 330→331）→ FAIL fails=3，命中 immutable changed；
  3. `scope_player_side`（改 `scripts/battle/triple_rule.gd` 注释）→ FAIL fails=1，命中 immutable scripts；
  4. `lock_021`（`P1_P2_DAMAGE_MULT` 0.21→0.22）→ FAIL fails=2，命中锁定 0.21；
  5. `lock_reconcile_heal_potion`（删 heal_potion 和解分支）→ FAIL fails=2，命中三路和解；
  6. `lock_hp_floor`（删 P3 1 HP 钳制）→ FAIL fails=2，命中 1 HP 钳制；
  7. `hp_over_line`（shattered_king hp 600→700）→ FAIL fails=4，命中 HP 过线上限 600。
- A2 只记录：阶段 9B 最终工作树复跑 `tools/w15_survival_probe.tscn --node=1 --hp=110 --seeds=2001..2020 --speed=20`（隔离 APPDATA/TEMP，`--out` 指向 `a2_node/`；`W15RUN|rc=0|elapsed=133`，`W15SURV|DONE|rows=433|acts=60`）。结果与阶段 7 `a2_node/survival_results.json` 逐字段一致（JSON 深度相等 true；60 acts / 433 rows）：死亡 58/60（ACT1 18/20、ACT2 20/20、ACT3 20/20）、A 0/60、B 23/300（7.7%）、三房均不死 45/300、三房均未治疗 180/300、CAP 4。只记录、不设目标、不阻塞、未改 A2/玩家侧。

## 7. 常量重钉（先红后重钉，两次独立读数一致）

- 重定前（HEAD `d93ad94b` 最终房间/测试/旧常量，隔离 APPDATA）先红：
  - legacy standalone：`checks=3869 total_checks=3871 fails=2`，红点为 `Run D 回合常量 = 245（实测 208）` 与 `覆盖收敛：checks 恒为 4219（本次 3869）`；rooms 25 PASS；skipped=13。
  - node standalone：`checks=5927 total_checks=5929 fails=2`，红点为 `Run D 回合常量 = 290（实测 280）` 与 `覆盖收敛：checks 恒为 6123（本次 5927）`；rooms 28 PASS；skipped=13。
- 重钉 `tests/smoke_root.gd`（并入测试提交 `d93ad94b`）：legacy `EXPECTED_CHECKS` 4219→**3869**、`RUN_D_EXPECT_TOTAL_TURNS` 245→**208**；node `EXPECTED_CHECKS_NODE` 6123→**5927**、`RUN_D_EXPECT_TOTAL_TURNS_NODE` 290→**280**。
- 重钉后两次独立进程（`logs/smoke_root/legacy_verify_a.log`、`legacy_verify_b.log`、`node_verify_a.log`、`node_verify_b.log`）读数完全一致：
  - legacy：`SMOKE|RESULT PASS (checks=3869 total_checks=3871 fails=0 skipped=13)` / Run D rooms=25 turns=208；
  - node：`SMOKE|RESULT PASS (checks=5927 total_checks=5929 fails=0 skipped=13)` / Run D rooms=28 turns=280。

## 8. 收口门禁（双 quick + legacy full 121 + 定向）

- legacy quick `run_smoke.bat --quick`（HEAD `d93ad94b`，隔离 APPDATA/TEMP，外层日志 `logs/quick_legacy_outer.log`）：EXIT=0，1012s，`SMOKE|RESULT PASS (checks=3869 total_checks=3871 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；Run D：房数 25、回合 208（`logs/quick_legacy_rund.txt`）。
- node quick `run_smoke.bat --quick --release`（隔离 APPDATA/TEMP，外层日志 `logs/quick_node_outer.log`）：EXIT=0，1098s，`SMOKE|RESULT PASS (checks=5927 total_checks=5929 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；Run D：房数 28、回合 280（`logs/quick_node_rund.txt`）。
- 首轮 quick 曾因 `tests/enemy_bugfix_contract_test.gd` C10 仍硬编码旧 `rule_punish_mult=2.0`（期望 34）在 `smoke_enemybugfix.log` 报 `BUGFIX|RESULT FAIL (checks=50 fails=2)`（LOGCHECK BAD 1 处）；已改为 17×1.9→32 并 amend 入 `d93ad94b`，定向 `BUGFIX|RESULT PASS (checks=50 fails=0)` 后重跑双 quick 全绿（上条）。
- legacy full 121（`run_smoke.bat --full`，代码/测试/常量 HEAD `d93ad94b`，单条运行，隔离 APPDATA/TEMP，外层日志 `logs/full_legacy_outer.log`）：EXIT=0，2156s，121/121 步 ok；
  - 步骤 4：`SMOKE|RESULT PASS (checks=3869 total_checks=3871 fails=0 skipped=13)`；
  - `[smoke] DEV: 0 (signature out-of-band + structural exceptions)`；
  - `LOGCHECK: OK (120 suite logs + 1 assertion steps)`；
  - `[smoke] recorded last --full: d93ad94b at 2026-12-23T03:44:13`；
  - `[smoke] RESULT: ALL GREEN`；无失败套件；
  - Run D（内部 `smoke_full.log`）：房数常量=实测 **25**、回合常量=实测 **208**（`logs/full_legacy_rund.txt`）。

## 9. 提交列表与证据索引

```text
129f28f5 开工 HEAD（阶段 9A 收口）
4052e6f9 data: 阶段 9B B 目标政策与用户裁决（B / A2 否 / 0.21 是）
076d0df9 fix(monster): 呓语教徒 锁后强化攻击×1.6→×1.45
12f61479 fix(monster): 躁怒元素使 狂暴攻击×2.0→×1.74、抑郁攻击×0.90→×0.86
17587401 fix(monster): 无名虚空 P2 攻击×0.85→×0.82
abc7294a fix(monster): 天平审判官 违逆重击×2.0→×1.9
6a37add7 fix(monster): 终末庄家 反噬3%→1.5%、收注重击×1.25→×0.8
4cb925af fix(monster): 圣盾守关 强化重击×1.65→×1.05
1b269a14 fix(monster): 湮灭领主 自损6%→20%、虚弱×0.8→×0.5、重击递增+1%/上限+5%
e148f9ac fix(monster): 终焉守望 重击护盾穿透 20%→10%
3730367e fix(monster): 耻辱审判官 罪业×0.09、P3低血×1.7、攻击×0.95
b8ec9efe fix(monster): 碎裂魔王 愤怒×1.15→×0.9、恐惧×0.9→×0.85、叠甲+6/上限36
622dd001 fix(monster): 深渊监视者 P3攻击×1.4→×1.05、注废倍率与低血/上限下调
95388a08 fix(monster): 勇者的阴影 P2 镜像回敬加成 5%→0.8%
d93ad94b test: 阶段 9B B 目标调值收口（W12BAND 重钉/契约与常量/负例门禁；含 C10 断言同步）（代码/测试/常量 HEAD）
docs(monster): 阶段 9B B 目标调值收口回报 + 交接/台账（本提交）
```

- 证据索引（`docs/_evidence/monster_stage9_2026-12-23/`）：
  - `report.md`（本文）、`final_61_table.md`、`acceptance_summary.json`、`negative_cases.json`
  - `raw/`（阶段 9 唯一 12 JSON）、`archive_stage7_raw/`（旧 raw 只读 + `SHA256SUMS.txt`）、`archive_stage7_active.json`
  - `manifest.json`、`baseline_61.json`、`anomalies.json`（47 条）、`stage7_to_stage9_diff.json`、`a2_node/`
  - `logs/`：`raw_driver.log`、`raw_driver_b.log`、`raw/*.log`、`stage0_verify.log`、`stage0_report.log`、`stage9_merge.log`、`stage6_summary.log`、`stage9_verify.log`、`smoke_root/*.log`、`targeted/*.log`、`negative/*.log`、`quick_legacy_outer.log`、`quick_node_outer.log`、`full_legacy_outer.log`、`quick_legacy_rund.txt`、`quick_node_rund.txt`、`full_legacy_rund.txt`。
- 关键文件：`tests/data/stage9_b_policy.json`、`tests/data/stage9_scope_baseline.json`、`tools/monster_stage9_merge.py`、`tools/monster_stage9_verify.py`、`tests/w12_band_contract_test.gd`、`tests/data/monster_band_final.json`、`tests/data/monster_band_exceptions.json`、`tests/data/final_boss_stage6_measured.json`、`tests/smoke_root.gd`、`tests/t3k_intent_profile_test.gd`。
- 收尾清理：`.tmp_9b_*` 临时工作目录/日志清理（保留非本单产物的既有未跟踪 docs 文件）；未 push。

## 附录 A：61 只最终验收表（与 `final_61_table.md` 一致）


# 阶段 9 · 61 只最终验收表（唯一数据 = 阶段 9 raw / `tests/data/monster_band_final.json`）

| config_id | 怪物 | 幕/类型 | duty | HP base/eff | ATK base/eff | 甲 | 机制(gimmick) | 机制说明 | S3 中位(旧口径) | S3 真实中位 | 真实通关/死亡 | 通关% | 死亡% | 净损中位(封顶/原始) | 带/例外 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `a1_brute_none` | 重锤蛮兵 | 1/normal | base | 144/168 | 16/17 | 0 | normal_trait_gimmick | 首拍重击 / 之后每3拍一次重击 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 42.0 / 42.0 | 带 1–4 |
| `a1_bulwark_poison` | 毒壳壁垒 | 1/normal | base | 141/164 | 12/13 | 0 | normal_trait_gimmick | 入场24护甲 / 破甲后只跳过下一次攻击 / 每3拍补甲至24 | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `a1_elite_brute_ice` | 寒铁精英 | 1/elite | output | 150/204 | 20/23 | 0 | w9_elite_gimmick | 锁轮拍叠甲+冻结1列 → 下一拍强化攻击×1.6必兑现 → 重击；破甲解冻并把强化攻击延后1拍；2层甲封顶后循环继续。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–3 |
| `a1_elite_caster_poison` | 毒疫术士 | 1/elite | operation | 184/250 | 17/20 | 0 | w9_elite_gimmick | 攻击挂毒+1、毒雾每回合+1（双路）；8层爆炸-30；爆炸前1拍公开层数，爆炸后停毒1拍。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 22.0 / 22.0 | 带 1–3 |
| `a1_hexer_none` | 窃语咒师 | 1/normal | operation | 108/147 | 12/14 | 0 | normal_trait_gimmick | 每3拍第1拍注废1列+0.5×攻击 / 目标列宣告时确定 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 7.0 / 7.0 | 带 1–4 |
| `a1_striker_light` | 辉光游侠 | 1/normal | build | 120/140 | 13/14 | 0 | normal_trait_gimmick | 每3拍第2拍架16甲 / 当拍未破则下拍重击×1.5 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 14.0 / 14.0 | 带 1–4 |
| `a1_swarm_ice` | 冰锋群蝠 | 1/normal | base | 85/99 | 10/11 | 0 | normal_trait_gimmick | 首拍冻结1列 / HP≤50%后每3拍双段60%×2 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 11.0 / 11.0 | 带 1–4 |
| `a1_trickster_dark` | 暗影诡匠 | 1/normal | operation | 114/155 | 14/16 | 0 | normal_trait_gimmick | 每3拍第1拍锁1列+0.5×攻击 / 目标列宣告时确定 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 8.0 / 8.0 | 带 1–4 |
| `a2_brute_dark` | 暮色蛮兵 | 2/normal | base | 161/355 | 14/20 | 0 | normal_trait_gimmick | 每3回合重击，意图可预告。 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 59.0 / 59.0 | 带 2–4 |
| `a2_brute_none` | 铁臂蛮兵 | 2/normal | base | 161/355 | 14/20 | 0 | normal_trait_gimmick | 每回合首次受击+1铁胃（上限2） / 满2层下一拍改为重击并清层 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 59.0 / 59.0 | 带 2–4 |
| `a2_bulwark_light` | 圣壳壁垒 | 2/normal | build | 150/331 | 8/12 | 24 | normal_trait_gimmick | 入场24护甲 / 破甲后2拍补回14护甲（可循环，补甲拍仍攻击） | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 27.0 / 27.0 | 带 2–4 |
| `a2_bulwark_none` | 石壳壁垒 | 2/normal | build | 130/287 | 8/12 | 24 | normal_trait_gimmick | 入场24护甲 / 每次破壳本拍改为重击，随后补回10护甲 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 27.0 / 27.0 | 带 2–4 |
| `a2_caster_poison` | 毒雾术士 | 2/normal | operation | 120/309 | 11/17 | 0 | normal_trait_gimmick | 每3拍第1拍乱权（本回合带被污染），追加0.5×攻击 / 首次受击使你中毒2层 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 5.0 / 5.0 | 带 2–4 |
| `a2_elite_hexer_dark` | 深渊咒师 | 2/elite | operation | 173/445 | 13/21 | 0 | w9_elite_gimmick | 锁轮拍锁1列并向该列注1废铁；锁后强化攻击×1.45必兑现 → 恢复拍。 | 5.0 | 5.0 | 14/20 / 6/20 | 70.0 | 30.0 | 61.0 / 61.0 | 带 4–6 |
| `a2_elite_swarmking_fire` | 炎爆群王 | 2/elite | output | 260/669 | 6/9 | 0 | w9_elite_gimmick | P1每3拍自损3%（不致死）；HP<45%切冰、补甲28、循环改为 A H A，直伤×0.90但重击更密。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 17.0 / 17.0 | 带 4–6 |
| `a2_striker_dark` | 暗行游侠 | 2/normal | operation | 120/309 | 11/17 | 0 | normal_trait_gimmick | 入场目盲2回合（只藏预览，当前格仍可见） / 此后每4拍短目盲1回合；目盲期攻击×1.25 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 17.0 / 17.0 | 带 2–4 |
| `a2_swarm_fire` | 炎锋群蝠 | 2/normal | base | 145/320 | 9/13 | 0 | normal_trait_gimmick | 每3拍第3拍双段攻击（65%×2） | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 18.0 / 18.0 | 带 2–4 |
| `a2_trickster_none` | 迷面诡匠 | 2/normal | build | 119/262 | 9/13 | 0 | normal_trait_gimmick | 每3拍第2拍夺盾：你65%护盾→自身护甲 / 无盾则你下回合伤害×0.7 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 30.0 / 30.0 | 带 2–4 |
| `a3_brute_light` | 辉铁蛮兵 | 3/normal | base | 161/671 | 8/16 | 0 | normal_trait_gimmick | 每3拍第1拍自身攻击×0.75，其余拍正常重击循环。 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 39.0 / 39.0 | 带 3–6 |
| `a3_brute_none` | 深渊蛮兵 | 3/normal | base | 145/604 | 8/16 | 24 | normal_trait_gimmick | 入场24甲；每2拍第1拍重击；破甲让下一次重击延后1拍。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 51.0 / 51.0 | 带 3–6 |
| `a3_bulwark_fire` | 熔壳壁垒 | 3/normal | build | 170/708 | 8/16 | 24 | normal_trait_gimmick | 入场24甲；有甲时每回合首次受击使你灼烧+1；破甲后不再触发。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 61.0 / 61.0 | 带 3–6 |
| `a3_bulwark_none` | 黑曜壁垒 | 3/normal | build | 170/708 | 8/16 | 20 | normal_trait_gimmick | 入场20甲；每4拍第1拍补10甲；当前护甲每点使重击+2%（上限+50%）。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 44.0 / 44.0 | 带 3–6 |
| `a3_caster_ice` | 霜语术士 | 3/normal | operation | 380/1847 | 11/24 | 0 | normal_trait_gimmick | 每3拍第3拍冻结2列；下一拍直接攻击×1.25。 | 5.0 | 5.0 | 40/40 / 0/40 | 100.0 | 0.0 | 54.0 / 54.0 | 带 3–6 |
| `a3_elite_trickster_dark` | 终末庄家 | 3/elite | operation | 178/865 | 15/32 | 0 | w9_elite_gimmick | 发牌（注废1列+反噬2回合，每次1.5% maxHP）→ 跟注（玩家决定换不换符号）→ 收注（重击×0.8）。 | 14.0 | 8.0 | 7/20 / 13/20 | 35.0 | 65.0 | 110.0 / 116.0 | 例外 |
| `a3_elite_warden_light` | 圣盾守关 | 3/elite | output | 190/923 | 14/30 | 0 | w9_elite_gimmick | 锁轮拍补甲并锁1列 → 真实攻击必兑现 → 强化重击×1.05；破甲取消强化攻击并开1拍恢复窗。 | 16.0 | 8.0 | 7/20 / 13/20 | 35.0 | 65.0 | 110.0 / 111.0 | 例外 |
| `a3_striker_light` | 圣辉游侠 | 3/normal | base | 190/792 | 9/18 | 0 | normal_trait_gimmick | 每3拍第3拍重击，其中35%伤害穿透护盾。 | 5.0 | 5.0 | 20/20 / 0/20 | 100.0 | 0.0 | 48.0 / 48.0 | 带 3–6 |
| `a3_swarm_poison` | 毒针群蝠 | 3/normal | build | 520/2167 | 7/14 | 0 | normal_trait_gimmick | 每3拍第3拍双段攻击（60%×2），每段各附1层毒。 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 20.0 / 20.0 | 带 3–6 |
| `a3_trickster_dark` | 深渊诡匠 | 3/normal | operation | 190/923 | 12/26 | 0 | normal_trait_gimmick | 每3拍第1拍吸能-3（当拍仍是直接攻击）。 | 4.0 | 4.0 | 40/40 / 0/40 | 100.0 | 0.0 | 63.0 / 63.0 | 带 3–6 |
| `abyssal_cantor` | 深渊咏者 | 2/elite | operation | 225/579 | 18/28 | 28 | w9_elite_gimmick | 固定锁同一列并咏唱（被打断后下一轮仍可再次咏唱）→ 下一拍重击；用另外两列满足「对子或同元素」即打断、清空护甲并退化为普通攻击。 | 5.0 | 5.0 | 20/20 / 0/20 | 100.0 | 0.0 | 44.0 / 44.0 | 带 4–6 |
| `acid_golem` | 锈铁傀儡 | 1/elite | output | 175/238 | 12/14 | 26 | w9_elite_gimmick | 攻击拍补甲 → 锁轮拍冻结1列并附加腐蚀（护盾收益-35%）→ 重击；破甲解腐蚀并把重击延后1拍。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 14.0 / 14.0 | 带 1–3 |
| `annihilation_apostle` | 湮灭使徒 | 3/normal | base | 190/792 | 12/24 | 0 | normal_trait_gimmick | 每4拍第3拍250%重击，之后自损3%（不致死）。 | 5.0 | 5.0 | 20/20 / 0/20 | 100.0 | 0.0 | 65.0 / 65.0 | 带 3–6 |
| `annihilation_lord` | 湮灭领主 | 3/elite | output | 360/1750 | 10/21 | 0 | w9_elite_gimmick | 高倍率重击（每循环+1%，上限+5%，行动后自损20%不致死）→ 虚弱拍×0.5不追加干扰 → 普通攻击。 | 8.0 | 8.0 | 11/20 / 9/20 | 55.0 | 45.0 | 67.5 / 67.5 | 带 8–11 |
| `beguiling_lantern` | 迷魂灯笼 | 2/normal | operation | 150/386 | 12/19 | 0 | normal_trait_gimmick | 每3拍第1拍夺轮1列（宣告定列，短预警），追加0.5×攻击 / 其余两列仍可控 | 3.0 | 3.0 | 40/40 / 0/40 | 100.0 | 0.0 | 20.0 / 20.0 | 带 2–4 |
| `blasphemy_priest` | 邪颂祭司 | 2/elite | output | 270/694 | 6/9 | 0 | w9_elite_gimmick | 每4拍第2拍自损4%（不致死）→ 玩家+3毒 → 本次重击×1.5（真实预告）。 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 19.0 / 19.0 | 带 4–6 |
| `collapsing_core` | 坍缩星核 | 3/normal | build | 185/771 | 7/14 | 0 | normal_trait_gimmick | HP首次低于40%时易伤2回合，易伤期间攻击+40%（只触发一次）。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 41.0 / 41.0 | 带 3–6 |
| `corrupted_slime` | 腐化史莱姆 | 1/normal | base | 110/128 | 13/14 | 14 | normal_trait_gimmick | 每3拍第3拍为毒液攻击 / 伤害并附中毒1层 | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `cracked_statue` | 裂石像 | 1/normal | operation | 120/163 | 12/14 | 20 | normal_trait_gimmick | 每3拍第2拍重击 / 首次破甲后下一拍行动失效 | 3.0 | 3.0 | 40/40 / 0/40 | 100.0 | 0.0 | 30.0 / 30.0 | 带 1–4 |
| `defiled_scribe` | 亵渎书吏 | 2/normal | operation | 155/399 | 13/21 | 0 | normal_trait_gimmick | 每次三连后下一拍反噬1回合 / 反噬期间重复同符号可付3% maxHP换符号（不致死） | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 19.5 / 19.5 | 带 2–4 |
| `ember_golem` | 余烬傀儡 | 1/normal | build | 110/128 | 11/12 | 0 | normal_trait_gimmick | 每回合首次受火伤回8HP / 非火伤害后失衡2回合（承伤+30%） | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 39.0 / 39.0 | 例外 |
| `final_watcher` | 终焉守望 | 3/elite | operation | 285/1385 | 10/21 | 32 | w9_elite_gimmick | 目盲拍只普通攻击 → 锁1列 → 锁轮后接重击（附加10%护盾穿透）；不再出现目盲回合重击/夺轮/乱权。 | 11.0 | 9.0 | 3/20 / 17/20 | 15.0 | 85.0 | 110.0 / 118.5 | 带 8–11 |
| `frost_bat` | 寒鳞蝠 | 1/normal | build | 105/122 | 10/11 | 0 | normal_trait_gimmick | 每次受击+1霜（上限5） / 满3层本拍改重击并清霜 | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `humus_worm` | 腐殖巨蠕 | 1/elite | operation | 167/227 | 13/15 | 0 | w9_elite_gimmick | 持续毒压；每4拍第4拍预告目标增益类别，下一拍剥离（可提前用掉）。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 16.0 / 16.0 | 带 1–3 |
| `riftsoul_wanderer` | 裂界游魂 | 3/normal | operation | 360/1750 | 20/43 | 0 | normal_trait_gimmick | 每3拍第3拍宣告同调（宣告拍同时造成直接伤害）；同调失败则本轮收益全无效（不追加重击）。 | 3.0 | 3.0 | 40/40 / 0/40 | 100.0 | 0.0 | 46.0 / 46.0 | 带 3–6 |
| `rust_blind_bat` | 锈盲蝠 | 1/normal | operation | 105/143 | 10/12 | 0 | normal_trait_gimmick | 首次受击后下一拍注废1列 / 此后每4拍第4拍注废+0.5×攻击（不叠加） | 1.0 | 1.0 | 40/40 / 0/40 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `shadow_acolyte` | 暗影信徒 | 2/normal | base | 145/320 | 12/18 | 0 | normal_trait_gimmick | 每4拍第2拍自损3% maxHP后重击×1.25 / 自损不致死 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 46.0 / 46.0 | 带 2–4 |
| `toxin_spore` | 毒孢菌 | 1/normal | build | 110/128 | 12/13 | 14 | normal_trait_gimmick | 入场10护甲 / HP首次<50%与<25%各放一次毒孢（毒+2） | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `void_echo` | 虚空回响 | 3/normal | operation | 160/778 | 10/21 | 0 | normal_trait_gimmick | 每4拍第4拍完整重复上一拍直接攻击；上一拍非攻击则改为普攻。 | 6.0 | 6.0 | 40/40 / 0/40 | 100.0 | 0.0 | 79.0 / 79.0 | 带 3–6 |
| `void_whisperer` | 虚空低语者 | 2/normal | build | 145/320 | 10/15 | 0 | normal_trait_gimmick | 每3拍第3拍以65%重复上一拍直接攻击 / 上一拍非攻击则改为普通攻击 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 22.0 / 22.0 | 带 2–4 |
| `abyss_watcher` | 深渊监视者 | 3/boss | operation | 480/2519 | 7/16 | 35 | abyss_erosion_gimmick | 循环 A A H，每回合注废（宣告期定列，基础×0.10、低血最多+0.15、上限20）；P2<66% 每3拍预告、下拍停轮强制重转，注废×1.3、护甲40；P3<33% 注废×1.6、攻击×1.05、护甲45；强制重转/吞噬后一回合不追加注废。净化、留攻击列、空档爆发。 | 13.0 | 11.0 | 3/20 / 17/20 | 15.0 | 85.0 | 110.0 / 111.0 | 带 10–13 |
| `acid_ghoul` | 酸蚀恶鬼 | 1/boss | operation | 220/323 | 15/18 | 10 | acid_bomb_gimmick | 毒液攻击挂2毒、纯毒拍只挂毒；10层爆炸-30（提前1拍公开），爆炸后毒囊暴露1拍仍会攻击。清净、暴露窗爆发。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 20.0 / 20.0 | 带 1–3 |
| `brittle_gargoyle` | 碎裂石像鬼 | 1/boss | operation | 270/397 | 25/30 | 8 | glass_cannon_gimmick | 石壳/石翼固定轮换：奇数拍反弹石屑（击杀一击不反弹），偶数拍展开不反弹并改多段小攻击。护盾挡反弹、展开窗爆发。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 35.0 / 35.0 | 带 1–3 |
| `cocoon_sentinel` | 茧居石雕 | 1/boss | output | 205/301 | 16/19 | 50 | cocoon_cycle_gimmick | 4拍开合：闭合3拍补甲50+回血4+注废；开合1拍甲0并强制重击。主动破甲可让闭合期缩短1拍。攒资源进开合爆发。 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 48.0 / 48.0 | 带 1–3 |
| `frozen_urn` | 冰封铁瓮 | 1/boss | operation | 220/323 | 17/21 | 24 | rust_armor_gimmick | 每3拍第1拍叠甲+10并冻结1列；HP<50%冻结2列并提前1拍预告；特殊三连破甲=解冻+取消下一次强化重击。破甲、清净。 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 38.0 / 38.0 | 带 1–3 |
| `grand_inquisitor` | 耻辱审判官 | 3/boss | operation | 430/2257 | 7/16 | 25 | shame_counter_gimmick | 循环 A H A；罪业只记空转与重复同符号（攻击×(1+罪业×0.09)）；P2<66% 提前1拍预告、下回合剥盾，剥盾后一回合不剥盾（攻击×0.9）；P3<33% 罪业归零、攻击×0.95、低血伤害×1.7、攻击不停。少空转、避重复、抓间隙输出。 | 12.0 | 8.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 129.0 | 带 10–13 |
| `hero_shadow` | 勇者的阴影 | 3/boss（最终） | none | 535/3033 | 30/69 | 40 | shadow_projection_gimmick | P1每2回合复刻前8个BOSS机制之一；P2<66%追加Act3机制并回敬符号；P3<20%放下武器，无法击杀——任意三连/治疗符号/恢复净化消耗品即和解通关。 | 15.0 | 15.0 | 11/20 / 9/20 | 55.0 | 45.0 | 107.0 / 107.0 | 只记录（不设硬带） |
| `manic_elementalist` | 躁怒元素使 | 2/boss | output | 325/903 | 8/13 | 15 | bipolar_phase_gimmick | P1 攻击×1.74、每3拍自损4%（不致死）；HP<50%切冰、补甲45、攻击×0.86并引入夺轮（循环 A S H）。P1抢攻，P2换火系/破甲。 | 7.0 | 7.0 | 20/20 / 0/20 | 100.0 | 0.0 | 72.0 / 72.0 | 带 6–8 |
| `maze_whisperer` | 迷宫低语者 | 2/boss | operation | 330/916 | 18/30 | 25 | whisper_lock_gimmick | 6拍轮转：注废→攻击→锁轮→强化攻击×1.5→乱权→攻击，每次干扰后必接直接攻击；HP<50%用混乱替换注废，无隐性随机乱权。净化、锁后强化拍防御、间隙输出。 | 7.0 | 7.0 | 20/20 / 0/20 | 100.0 | 0.0 | 51.0 / 51.0 | 带 6–8 |
| `nameless_void` | 无名虚空 | 2/boss | output | 300/833 | 18/30 | 20 | emotional_vacuum_gimmick | 每3拍封锁1拍（提前1拍预告、到期自动恢复）：封锁拍攻击×0.8，P1封护符、P2封锁升级为护符/技能交替。依靠武器/消耗品与集中输出。 | 7.0 | 6.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 136.0 | 带 6–8 |
| `scale_inquisitor` | 天平审判官 | 2/boss | operation | 285/791 | 17/28 | 25 | compulsion_rule_gimmick | 循环 律法→攻击→重击：宣告拍同时0.5×攻击，按真实带选可达律法；达成下次攻击×0.5，违逆重击×1.9（只乘一次）；HP<50%补甲并锁消耗品槽。遵律、换符号、防御。 | 8.0 | 6.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 119.0 | 带 6–8 |
| `shattered_king` | 碎裂魔王 | 3/boss | output | 600/3149 | 7/16 | 20 | split_ego_gimmick | P1 循环 A A H、火属性高攻（攻击×0.9）；P2<66% 切冰、循环 A H A、每回合叠甲+6（上限36，攻击×0.85）；P3<33% 切毒、循环 A A H、每回合挂毒2层；切换拍僵直不叠甲、不挂新毒，切换拍仍攻击。按阶段换元素、破甲、清净。 | 10.0 | 10.0 | 20/20 / 0/20 | 100.0 | 0.0 | 72.0 / 72.0 | 带 10–13 |
| `whispering_cultist` | 呓语教徒 | 2/boss | operation | 300/833 | 20/33 | 25 | whisper_lock_gimmick | 固定循环 锁轮→强化攻击×1.45（必兑现）→普通攻击；锁后不追加干扰。锁轮拍锁1列（宣告期定列），净化、利用锁符、间隙输出。 | 7.0 | 5.0 | 4/20 / 16/20 | 20.0 | 80.0 | 110.0 / 153.0 | 带 6–8 |
