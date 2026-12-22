# Seek Dead · 阶段 9A 最新美术/图标/符号改名收口验证回报（2026-12-22）

> 范围：只做收口验证与文档。开工 HEAD `f4e9955d`；代码/测试/常量 HEAD `6cc5b47e`（其后仅追加本 docs 提交）。
> 未改平衡、未改玩家侧、未改任何怪物/玩家数值或配置；未重跑/覆盖阶段 7 唯一 raw。

## 0. 结论

- 当前 HEAD `6cc5b47e` 双 quick 与 legacy full 121 全部通过：
  - legacy quick：`SMOKE|RESULT PASS (checks=4219 total_checks=4221 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`
  - node quick：`SMOKE|RESULT PASS (checks=6123 total_checks=6125 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`
  - legacy full 121：121 步全 ok / `SMOKE|RESULT PASS (checks=4219 total_checks=4221 fails=0 skipped=13)` / `LOGCHECK: OK (120 suite logs + 1 assertion steps)` /
    `[smoke] recorded last --full: 6cc5b47e at 2026-12-22T23:48:38` / `[smoke] RESULT: ALL GREEN`
- 阶段 9A 的 51 笔提交（`89f95c44..f4e9955d`）只涉及展示/图标/母版读取/改名，未改战斗数值与机制；
  验证中只提交了两笔收口修复：重钉 `tests/smoke_root.gd` 常量、按改名重导出 `docs/I2_正式候选冻结表_2026-11-30.md`。

## 1. 开工前置

- `git log --oneline 89f95c44..f4e9955d`：51 笔提交（技能/武器图标、符号图标直读 96 母版、怪物多形态立绘、
  `霜盾 → 寒霜壁垒` 改名；含 `tools/prep_*` 出图准备脚本）。
- `git diff --stat 89f95c44..f4e9955d -- scripts tests resources`：47 files changed, 260 insertions(+), 53 deletions(-)。
  - `scripts/` 13 files / +151 −2：12 个 `gimmick` 只加展示用立绘 `preload` 与 `_show_art()`（`ctrl.hud.set_enemy_art(...)`）；
    `scripts/ui/battle_hud.gd` 的 `set_enemy_art` 增加 `instant: bool = false`（直换纹理，无补间）；
    `scripts/ui/reel_spin_view.gd` 的 `source_icon()` 为 `/symbols/16/` 增加 `res://assets/icons/symbols/_master/%s_96.png` 候选。
  - `resources/` 31 files / +103 −45：14 个 `resources/skills/*.tres` 的 `icon` 由 emoji 改为 `""` 并绑定 `icon_tex`；
    15 个 `resources/symbols/*.tres` 增加 `icon_tex`；`frost_ward.tres` 名称与 `frost_dagger.tres` 的 `mechanism_summary` 霜盾→寒霜壁垒。
  - `tests/` 3 files / +6 −6：仅 `loot_frequency_test.gd`、`t3_phase3_ward_contract_test.gd`、`weapon_archetype_test.gd` 的文案断言/注释改名。
  - `tests/data` 与 `docs/_evidence/monster_stage7_2026-12-20` 在 `89f95c44..f4e9955d` 与 `89f95c44..HEAD` 均零改动。
- 首次导入：新 PNG 尚无 `.import`；未导入时 `--core` 因 `No loader found for resource: res://assets/icons/symbols/16/ember_ward.png`
  等解析错误空转。已用隔离 APPDATA/TEMP 执行 `<godot> --headless --path . --import`（276 steps，无 tracked 改动）后继续。

## 2. 常量漂移与重钉（只改测试常量）

开工记录常量：legacy 4261 / 25 / 245；node 6067 / 28 / 275。

| 口径 | 重钉前首读（HEAD `f4e9955d`） | 9A 前工作树 `89f95c44` 对照 | 重钉后（`81b42548`） |
|---|---|---|---|
| legacy checks | `4219`（`fails=1`，唯一红点：`覆盖收敛：checks 恒为 4261（本次 4219）`） | 同一轨迹 `4219 / fails=1` | **4219** |
| legacy Run D | rooms 25 / turns 245 PASS | 同 | 25 / 245（未变） |
| node checks | `6123`（`fails=2`：常量自身 + `Run D 回合常量 = 275（实测 290）`） | 同一轨迹 `6123 / fails=2` | **6123** |
| node Run D | rooms 28 / turns **290** | 同 | 28 / **290**（`RUN_D_EXPECT_TOTAL_TURNS_NODE` 275→290） |

- 红点由 9A 的展示/资源/改名相关测试覆盖变化引起；`89f95c44` 对照轨迹逐项一致，证明 51 笔提交未改变实际流程轨迹。
- 仅修改 `tests/smoke_root.gd` 常量（`81b42548`），未改任何怪物/玩家数值。
- 重钉后一致读数：standalone legacy `PASS (checks=4219 total_checks=4221 fails=0 skipped=13)`、node `PASS (checks=6123 total_checks=6125 fails=0 skipped=13)`；
  随后 legacy quick/full 均为 4219、node quick 为 6123（Run D rooms 25/28、turns 245/290），互一致。

## 3. 改名与冻结表修复

- 冻结表：legacy quick 首跑 `I7|RESULT FAIL (checks=16 fails=1 gaps=0)`，唯一失败
  `I7|FAIL|C8 冻结表再生成两次与提交文件零差异（119690 bytes，258 行）`；
  调试为提交文件仍含旧名 `符号强化 · 霜盾` / `「霜盾」` / frost_dagger 摘要 `霜盾`，而重生成已是 `寒霜壁垒`。
- 修复：用官方工具 `res://tests/tools/candidate_table_tool.tscn` 重导出
  `TABLE|rows=258|bytes=119696|write=0`，diff 仅上述两行（三处改名，无任何数值/字段变化），提交 `6cc5b47e`。
  单跑 I7：`I7|PASS|C8 冻结表再生成两次与提交文件零差异（119696 bytes，258 行）` / `I7|RESULT PASS (checks=16 fails=0 gaps=0)`。
- 旧名残留审计：`scripts/`、`tests/`、`resources/`、`scenes/`、当前活跃文档与测试零 `霜盾` 引用；
  仅历史文档/证据日志保留旧名（`docs/I2_正式候选冻结表_2026-11-30_历史基线.md`、
  `docs/全量怪物优化_W14_E0_规则冻结_2026-12-09.md`、`docs/_evidence/t3m0_audit_2026-11-28.md`、
  `docs/_evidence/t3m1_baseline_2026-11-28.md`、`docs/_evidence/w11b_segmented_2026-12-08/seg_67.txt`、
  `docs/_evidence/w12_stage1_2026-12-08/w12_stage6_weapon_matrix_test.log`）。

## 4. 未改战斗/既有契约核对

- 9A 未改 61 配置战斗数值/机制：`scripts/` 仅展示层（立绘/纹理/图标读取），`resources/` 仅 `icon`/`icon_tex`/改名文案；
  `tests/data` 零改动。
- 0.21、三路和解、P3 血锁，以及 `W12BAND`（`tests/data/monster_band_final.json`）与阶段 7 唯一 raw
  （`docs/_evidence/monster_stage7_2026-12-20/raw`）均未改动、未重跑/覆盖；相关契约套件（含 W11F/W12BAND 等）在本次 full/quick 全绿。

## 5. 当前 HEAD `6cc5b47e` 门禁读数（隔离 APPDATA/TEMP，前台单条）

| 运行 | 结果 | 关键行 | 耗时 |
|---|---|---|---|
| legacy quick（61 步） | EXIT=0 ALL GREEN | `SMOKE\|RESULT PASS (checks=4219 total_checks=4221 fails=0 skipped=13)`；`LOGCHECK: OK (61 suite logs + 0 assertion steps)` | 777s |
| node quick（`--quick --release`，61 步） | EXIT=0 ALL GREEN | `SMOKE\|RESULT PASS (checks=6123 total_checks=6125 fails=0 skipped=13)`；`LOGCHECK: OK (61 suite logs + 0 assertion steps)` | 943s |
| legacy full（121 步） | EXIT=0 ALL GREEN | 121/121 ok；`SMOKE\|RESULT PASS (checks=4219 total_checks=4221 fails=0 skipped=13)`；`LOGCHECK: OK (120 suite logs + 1 assertion steps)`；`[smoke] DEV: 0`；`[smoke] recorded last --full: 6cc5b47e at 2026-12-22T23:48:38` | 2333s |

- Run D（`smoke_full.log`）：legacy quick/full 25 房（末房 勇者的阴影 58 turns peaceful）、node quick 28 房（末房 勇者的阴影 54 turns peaceful）。
- 工作树：验证期间只改 `tests/smoke_root.gd` 与 `docs/I2_正式候选冻结表_2026-11-30.md`（均已提交），tracked 工作区无未提交改动；
  临时隔离目录 `.tmp_9a_*` 与 `.tmp_9a_old` 对照 worktree 在收尾时清理。

## 6. 提交

```text
81b42548 test: 阶段 9A 收口验证重钉 smoke_root 常量（legacy 4261→4219；node 6067→6123 / Run D 275→290）
6cc5b47e fix(test): 符号改名后重导出候选冻结表（霜盾→寒霜壁垒）
docs: 阶段 9A 最新美术/图标收口验证回报 + 交接/台账（本提交）
```
