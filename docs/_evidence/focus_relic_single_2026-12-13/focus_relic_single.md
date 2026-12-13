# 选房无默认高亮 + Boss 遗物单槽 · 实施与验收（2026-12-13）

> 工单：选房/选卡去掉默认高亮；Boss 遗物本局单槽，已占用时「保留当前 / 换成新的」二选一。
> 不改 ria / 怪物 / 商店 / 事件 / 节点骨架，不改任何数值；遗物不做仓库、不做营地切换、不退款。
> 起步 HEAD：`cc1a58bf`。

## 1. 选房/选卡：无默认高亮

| 场景 | 行为 |
|---|---|
| 固定单卡（4/7 精英、8 营地、9 Boss） | 显示后无焦点、无预选；点击或数字键 1 确认 |
| 单候选（幕间/方向战） | 同上；点击或数字键 1 确认 |
| 多候选 2/3 张 | 显示后无焦点；数字键 1/2/3 直接确认 |
| 方向键（无焦点） | 右 → 第一张；左 → 最后一张；之后正常循环 |
| 回车 | 仅当某张卡已有焦点时确认；无焦点回车不推进 |
| ESC 菜单 | 打开/关闭都不把焦点还给任何卡；关闭后仍无焦点 |
| 鼠标 | 行为不变，点击即确认 |

- `battle_hud.gd`：删除 `show_node_fork()` 末尾的 `_node_fork_cards[0].call_deferred("grab_focus")`；
  删除 `_on_esc_menu_closed()` 的焦点恢复块；`_move_node_fork_focus()` 保留「无焦点首次落首/末张」。
- 不改任何布局、样式、卡面字段与确认回调。

## 2. Boss 遗物单槽

| 情形 | 行为 |
|---|---|
| 空槽拿到第 1 件 | 直接装备 `run_relics=[p]`；图鉴/来源照旧；日志与弹窗提示「本局唯一遗物」 |
| 已有 1 件又拿到新遗物 | 不直接入账；`pending_boss_relic=p`，HUD 弹「保留当前 / 换成新的」 |
| 保留当前 | 新遗物只写跨局图鉴，本局丢弃；`run_relics` 不变，旧被动继续生效 |
| 换成新的 | `run_relics=[new]`；旧遗物丢弃、不返还；被动重算，只保留新遗物效果 |
| 二选一 UI | 两张卡只显示图标/名称/「保留当前遗物」「换成新遗物」；无默认焦点；数字键 1=保留 / 2=替换；无关闭/稍后 |
| HUD 遗物行 | 最多显示 1 件（旧档异常数组只显示第一件） |
| 自动化整跑 | `relic_ceremony_enabled=false` 时按「保留当前」自动收口，避免无输入软锁 |
| 旧档 >1 件 | 读档只保留第一件，日志记录丢弃，不补发；`SAVE_VERSION` 仍为 2 |
| 待决二选一存档 | `pending_boss_relic` 入档；读档恢复二选一，不自动替换 |

- `duel_controller.gd`：新增 `pending_boss_relic`。
- `loadout_system.gd`：`apply_charms()` 只读 `run_relics` 第一件；新局清空 pending。
- `reward_system.gd`：`grant_boss_relic` / `apply_boss_reward("boss_relic")` 共用
  `_acquire_boss_relic_path()`；新增保留/替换回调与 `restore_pending_boss_relic_choice()`。
- `run_save.gd`：存档/读档 `pending_boss_relic`；读档后规范化单槽并恢复待决二选一。
- `battle_hud.gd`：新增 `request_boss_relic_replace(current_path, new_path, on_keep, on_replace)`；
  选择后关闭弹层并由 `invalidate_state()` 同步刷新遗物行/状态；遗物行最多 1 件。

## 3. 测试

### 3.1 定向套件

| 套件 | 结果 | 覆盖 |
|---|---|---|
| `node_fork_ui_contract_test` | `PASS checks=155` | show 后无焦点；数字键确认；无焦点右/左落首末；无焦点回车不推进；ESC 开关后仍无焦点 |
| `boss_relic_ceremony_contract_test` | `PASS checks=51` | 空槽直装；第二件 pending；保留/替换；效果对比；pending 存读档；旧档多件规范化 |

### 3.2 反例（临时改坏 → 必红，已还原并复绿）

| 反例 | 注入 | 红证 |
|---|---|---|
| F1 show 默认抓焦点 | `show_node_fork()` 末尾恢复 `call_deferred("grab_focus")` | `NODEFORKUI|RESULT FAIL (checks=155 fails=2)`：`C2 初始无默认焦点/无预选`、`C2 无焦点按右键落到第一张` |
| F2 ESC 恢复焦点 | `_on_esc_menu_closed()` 恢复第一张 `call_deferred("grab_focus")` | `NODEFORKUI|RESULT FAIL (checks=155 fails=1)`：`C2 ESC 关闭后仍无默认焦点` |
| R2 第二件直入 | 已占用仍 `run_relics.append(p)` | `BOSSCEREMONY|RESULT FAIL (checks=50 fails=9)`：第二件未进 pending、二选一未展示、run_relics 变两件 |
| R3 保留仍生效 | `_on_boss_relic_keep()` 里追加新遗物并重算 | `BOSSCEREMONY|RESULT FAIL (checks=51 fails=5)`：保留后 run_relics 两件、替换/效果连带红 |
| R6 旧档多件全留 | 读档取消单槽规范化，且 `apply_charms` 读全部 | `BOSSCEREMONY|RESULT FAIL (checks=51 fails=2)`：旧档多遗物不止一件、丢弃的遗物仍生效（charge=1 thorns=0.20） |

还原后：`NODEFORKUI|RESULT PASS (checks=155 fails=0)`、`BOSSCEREMONY|RESULT PASS (checks=51 fails=0)`。

## 4. 存档语义

- `run_relics` 仍入档；新增 `pending_boss_relic`。`SAVE_VERSION` 仍为 2。
- 读档：先按单槽规范化（>1 只留第一件并记日志），再把 pending 挂回二选一；不自动替换。
- 保留/替换后清 pending；保留不把新遗物写入 `run_relics`，替换不返还旧遗物。
- 旧档无 `pending_boss_relic` 字段按空串处理。

## 5. 闸门

| 口径 | 结果 |
|---|---|
| node quick 第 1 次（`--release --quick`） | `SMOKE|RESULT PASS (checks=5829 total_checks=5831 fails=0 skipped=13)`，`[smoke] RESULT: ALL GREEN` |
| node quick 第 2 次（独立进程） | 同读数 `5829/5831/0/13`，`ALL GREEN` |
| legacy quick（重钉后） | `SMOKE|RESULT PASS (checks=4074 total_checks=4076 fails=0 skipped=13)`，`LOGCHECK: OK (61 suite logs)`，`ALL GREEN` |
| legacy full 121 | `SMOKE|RESULT PASS (checks=4074 total_checks=4076 fails=0 skipped=13)`，`LOGCHECK: OK (120 suite logs + 1 assertion steps)`，`[smoke] RESULT: ALL GREEN` |

- 常量重钉（均两次独立读数一致）：
  - node `EXPECTED_CHECKS_NODE=5829`、`RUN_D_EXPECT_ROOMS_NODE=28`、`RUN_D_EXPECT_TOTAL_TURNS_NODE=268`；
  - legacy `EXPECTED_CHECKS=4074`、`RUN_D_EXPECT_ROOMS_TOTAL=25`、`RUN_D_EXPECT_TOTAL_TURNS=207`。
- 漂移原因：本局遗物从「可叠加」变「单槽 + 自动化保留当前」，固定种子 bot 少拿后续 Boss 遗物
  增益，Run D 战斗变长；房间数不变。非数值/怪物/ria/商店/节点改动。
