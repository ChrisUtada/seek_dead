# Stage 2 · 奖励方向回报（2026-12-12）

> 目标：节点 2/3/6 生成「两个方向、同一敌人」的候选；战后 Draft 按 reward_tag ×2.5。
> 边界：本单只做数据层与最小方向卡，不做 Stage 3 的最终 UI / 三分辨率 / 全量 `--full`。

## 1. 起步 / 结束 HEAD

- 起步 HEAD：`cbfdb6e8`（Stage 1 复核通过后的远端 master）
- 代码/测试提交：
  - `63287069` feat(reward)
  - `6aaf9635` feat(nodes)
  - `12dc38e6` test(reward)
- 第 4 笔 docs 即本文件；三笔代码/测试提交之后工作树无脚本/测试改动，只剩本 docs 与既有未跟踪产物。

## 2. 四方向合法查询

`RewardSystem.has_legal_category(tag)` → `DraftComposer.has_legal_category`（复用正式
owned/disabled/invalid/eligibility_rule/full_hp 过滤，只读，不抽卡、不消耗 RNG）。

| tag | 新局结果 |
|---|---|
| symbol_mod | 合法 |
| rule_mod | 合法 |
| reel_control | 合法 |
| survival_resource | 合法 |
| bogus（非方向类别） | false |
| 全部奖励定义标记为已拥有 | 四个方向均 false |

## 3. 两方向 / 一方向 / 零方向

**两方向**（NODES N2 + NODEFLOW B1）：
节点 2/3/6 各生成 2 张候选；两张 `reward_tag` 不同且都属于四方向；两张
`room_path` 完全相同（同一敌人）。方向卡选定后进入普通战，节点 `reward_tag` 与
`DuelController.node_reward_tag` 一致。

**一方向**（NODEFLOW P0b + NODES N9）：
- 控制器：节点 2 候选截断为 1 → 自动 `chosen=0`、不弹方向卡、直接进入普通战，
  `node_reward_tag` 等于该方向。
- 数据层：stub 只返回 `rule_mod` → 1 张候选，`choose(0)` 写入 `rule_mod`，
  `materialize_node()` 返回普通战。

**零方向**（NODEFLOW P0b + NODES N9）：
- 控制器：清空候选 → 不写选择、不弹卡、直接进入已冻结敌人的普通战，
  `node_reward_tag == ""`（本次原始 Draft）。
- 数据层：stub 返回空 → 0 候选；`materialize_node()` 用冻结 `enemy_path` 进战斗，
  `reward_tag == ""`。

## 4. ×2.5 前后类别权重与 Draft 读数

新局一次真实 `compose`（无 loadout 额外定义时，武器/技艺不在池内）：

- 放大前：`reel_control=20.0, rule_mod=33.3333, survival_resource=13.3333, symbol_mod=33.3333`
- `reward_tag=rule_mod` 放大后：`reel_control=13.3333, rule_mod=55.5556, survival_resource=8.8889, symbol_mod=22.2222`

断言：两次总和均为 100；非 tag 类别同比例缩放；tag 类别 = 同比例 ×2.5。
Draft 前后均为 3 张；重抽仍为 3 张；槽位/品质/类别内 base_weight/稀有度/上限的
代码路径未改（只替换类别权重字典）。

## 5. 重抽保留 tag / tag 失效遥测

- `compose_reroll(..., "rule_mod")`：`last_reward_tag == "rule_mod"`、
  `last_reward_tag_applied == true`，仍出 3 张。
- 全部 `rule_mod` 定义标记已拥有后再 `compose(..., "rule_mod")`：
  `applied=false`，`rule_mod` 从类别权重中消失，其余类别重新归一化到 100，仍出 3 张。
- `RunTelemetry.on_reward_tag`：applied / unavailable 各累加 1；
  事件流分别写 `reward_tag_applied` / `reward_tag_unavailable`。
- 战利品视图写入 `reward_tag` / `reward_tag_applied`；重抽视图沿用同一 tag。

## 6. 战斗后、领取前读档

- NODES：方向战 `choose(0)` 后存档，顶层 `node_reward_tag` 与
  `nodes.current.reward_tag` 均等于所选方向；`nodes.current.index == 2`；
  `from_dict` 恢复节点 2、方向与候选，候选逐项一致（不重掷）。
- NODEFORKUI：节点 2 击破后、领取前存档并 `load_run`，`run_nodes.index == 2`、
  `node_reward_tag` 与 `current_reward_tag()` 均保留原方向；随后继续正常推进。

## 7. 双口径 quick / core 读数

| 口径 | 结果 | checks / total / fails / skipped | Run D rooms / turns |
|---|---|---|---|
| node quick 第 1 次（`--release`） | ALL GREEN | 4618 / 4620 / 0 / 13 | 28 / 219 |
| node quick 第 2 次（`--release`） | ALL GREEN | 4618 / 4620 / 0 / 13 | 28 / 219 |
| legacy quick（默认 `SEEK_DEAD_LEGACY_NODES=1`） | ALL GREEN | 3738 / 3740 / 0 / 13 | 25 / 194 |
| `--core`（15 步） | ALL GREEN | 3738 / 3740 / 0 / 13 | 25 / 194 |

重钉一次：`EXPECTED_CHECKS_NODE 4303 → 4618`、`RUN_D_EXPECT_TOTAL_TURNS_NODE 188 → 219`。
node 口径两次独立进程读数一致；legacy 口径未变。

**`max_room` 语义澄清（Stage 1 记录项）**：
`max_room` = 驱动实际进入并采样的最大 1-based 房号（`room_index + 1`），不是
`ROOMS.size()`。本单直跑 node `smoke_root` 的日志显示终局已进入并击破
`ROOM|enter|28/boss|勇者的阴影`、`ROOM|won|28|勇者的阴影|20turns|peaceful`，
`max_room` 实测为 28；Stage 1 记录的 `max_room=26` 是旧读数。终局 Boss 就是房 28，
不存在「append 未算进房号」的偏差。

## 8. 三条反例（均实测转红后还原）

| 反例 | 实测红行 | 结果 |
|---|---|---|
| 去掉 ×2.5（`REWARD_TAG_MULT=1.0`） | `NODES|FAIL|N9 tag 类别 ×2.5（33.3333→33.3333）` | checks=236 fails=1 |
| 两个候选分别抽敌人 | `NODES|FAIL|N2 节点 2 两候选同一敌人路径` | checks=236 fails=1 |
| 去掉 tag 存档 | `NODES|FAIL|N9 存档保留 node_reward_tag（symbol_mod）` | checks=236 fails=1 |

还原后 `NODES|RESULT PASS (checks=236 fails=0)`。

## 9. 提交清单

1. `63287069` feat(reward)：`has_legal_category` + `reward_tag` ×2.5 + 重抽/遥测
2. `6aaf9635` feat(nodes)：节点 2/3/6 两方向同敌人 + 方向流 + 存档
3. `12dc38e6` test(reward)：方向/权重/同敌人/重抽/存档 + 三条反例 + 门禁重钉
4. docs：本回报

未做：Stage 3 最终 UI、三分辨率、`--full`；未改怪物数值/ria、未新增奖励定义
（`RewardRegistry.count() == 18` 断言）。
