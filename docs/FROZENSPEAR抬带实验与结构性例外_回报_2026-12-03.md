# FROZENSPEAR 抬带实验与结构性遮蔽例外 · 回报（2026-12-03）

工单：A 组抬带实验 + B 组例外条款 + C 组余量记录 + D 组验收。
HEAD：`2d1e30ae`（开单时）｜引擎：`D:\Godot\Godot_v4.7-stable_win64.exe`

## 1. 结论

- **A3 判定：越界 → 回退 priority=20，启用 B 组。**
- `SIG_W02_FROZENSPEAR` 抬到 `priority=21` 后实测 **28.4%**（种子最高 30.3%），越过 25% 上限 3.4pp。
  这不是「优先级偏低」，而是「条件偏宽」：冻原枪在场时它接管了原本被 ZERO 遮蔽的全部手牌。
  按工单回退 20，登记为**结构性遮蔽例外**（带上界推导、上限 2 条）。
- 其它签名读数逐字不变；全量为绿（详见 §5）。

## 2. A 组：抬带实验

### A1 改动

只改 `resources/patterns/sig_frozen_spear.tres` 的 `priority = 20 → 21`；
`match_rule / effect_params / pattern_tier / key_paths` 一律未动。验证后已回退 `priority = 20`（资源零净变更）。

### A2 读数（官方 `pattern_sample_run`，5 种子 × 1200 轮）

| 签名 | 改前（20） | 改后（21） | 必须不变 | 结果 |
|---|---|---|---|---|
| `SIG_W02_FROZENSPEAR` | 5.7%（5.7/5.8/5.3/4.8/6.3） | **28.4%（27.8/28.2/28.4/29.3/30.3）** | — | 越界 |
| `SIG_W02_ICESTAFF` | 17.3%（17.8/19.7/16.9/17.3/17.2） | 17.3%（17.8/19.7/16.9/17.3/17.2） | 是 | **逐字不变** |
| `SIG_W01_FIRESWORD` | 20.3% | 20.3% | 是 | 不变 |
| `SIG_W01_FLAMESTAFF` | 15.3% | 15.3% | 是 | 不变 |
| `SIG_W01_INFERNO` | 19.8% | 19.8% | 是 | 不变 |
| `SIG_W03_VENOMQUEEN` | 19.6% | 19.6% | 是 | 不变 |
| `SIG_W04_SUNFORGED` | 9.1% | 9.1% | 是 | 不变 |
| `SIG_W01_CINDERCLEAVER` | 23.0% | 23.0% | 是 | 不变 |

关于「四条对照」的口径说明：官方 harness 只测量 `SIG_W02_ICESTAFF`；
`SIG_W02_ICEGUN` / `SIG_W02_ZERO` / `SIG_W02_GLACIER` 当前不在 `NEW_SIG_CASES` 中，**没有官方读数可对比**。
它们在结构上不受影响：三者 `key_paths` 均不含 `frozen_spear`，FROZENSPEAR 的构筑
（`frozen_spear + absolute_zero`）外，`find_signature` 对其行为与改前逐字相同。
本轮以 `SIG_W02_ICESTAFF` 的逐字一致作为决胜链敏感性的实证。

### A3 判定

`28.4% > 25%` → **回退 20，走 B 组登记例外**。
顺带验证了工单里的预判：若 21 直接顶过 25%，说明条件本身偏宽（它只需要两张冰伤 + 冻原枪牌），
此时应收紧条件而不是抬高优先级；本轮未擅自收紧，等下一单裁决。

## 3. B 组：结构性遮蔽例外

### B1 例外条款（已入基线 §17.6）

> 因同基础更高层签名遮蔽导致的下限不足，可登记为例外，前提是同时给出上界推导：
> 说明哪些手牌集合能触发、哪些被谁接管、为什么无法再高。

例外表：

| 签名 | 实测 | 下界 | 遮蔽者 | 上界推导 | 处理 |
|---|---|---|---|---|---|
| `SIG_W02_FROZENSPEAR` | 5.7% | 8% | `SIG_W02_ICESTAFF`(rare/20)、`SIG_W02_ZERO`(epic/20) | W02 的 `ice_crystal` 仅 `ice_staff` / `absolute_zero` 能产；测量构筑不带冰杖，ICESTAFF 不参与；`ice_shot` 在场时 ZERO(epic/20) 同优先级按层级接管，剩 5.7%。抬到 21 实测 28.4% 越上限，故 20 是结构上界 | 登记结构性例外 |

### B2 自动检查

`tests/pattern_sample_run_test.gd`：

- 新增 `SIGNATURE_STRUCTURAL_EXCEPTIONS`（当前仅 FROZENSPEAR，附上界推导文本）。
- `_judge_signature` 的越界分支顺序：**结构性例外 → 已登记 → 新引入**。
  结构性例外输出 `PATTERNSIG|ID|越界-结构性例外（原因）|推导`，与 `越界-已登记` 明确区分。
- 结构性例外计入 DEV 显示但保持 PASS：`PATTERNSIG|RESULT PASS (... out_of_band=0 exempt=1)`；
  第 51 步的 `findstr /C:"PATTERNSIG|RESULT PASS"` 仍为 ok，不静默通过（日志里有完整原因）。
- `run_smoke.bat` 的 DEV 汇总改为 `out_of_band + exempt`，标签
  `DEV: N (signature out-of-band + structural exceptions)`。

### B3 上限

- `STRUCTURAL_EXCEPTION_MAX := 2`；`_test_new_signature_gate` 开头硬断言清单 ≤ 2 条，
  超过即 `_check(false)` → 套件 FAIL。当前 1/2。

## 4. C 组：余量记录（不改）

- `SIG_W01_CINDERCLEAVER` 中位 **23.0%**（种子 21.6 / 21.5 / 24.7 / **25.9** / 23.0），
  距 25% 上限仅 2pp，单种子已到 25.9%。属「单次中位达标但余量不足」；
  **任何触碰 W01 火系符号/权重的改动都必须复测本条**。
- `SIG_W02_FROZENSPEAR` 最终处理：**回退 20 + 登记结构性例外**（不抬带）。

## 5. D 组：验收

### 定向

| 套件 | 结果 |
|---|---|
| `pattern_sample_run_test` | `PATTERNSAMPLE\|RESULT PASS (checks=73 fails=0)`；`PATTERNSIG\|RESULT PASS (checks=8 in_band=7 out_of_band=0 exempt=1)` |
| `d5_signature_contract_test` | `D5SIG\|RESULT PASS (checks=107 fails=0)` |
| `pattern_contract_3slot_test` | `PAT3SLOT\|RESULT PASS (checks=308 fails=0)` |
| `stage5_mastery_rarity_test` | `STAGE5\|RESULT PASS (checks=209 fails=0)` |
| `stage6_weapon_matrix_test` | `STAGE6\|RESULT PASS (checks=954 fails=0)` |

### 全量 `run_smoke.bat --full`

```text
[50/93] Pattern sample run ... ok
[51/93] Pattern signature judgment: PATTERNSIG RESULT PASS required ... ok
...
[93/93] T4 damage event queue ... ok
[smoke] DEV: 1 (signature out-of-band + structural exceptions)
LOGCHECK: OK (92 suite logs + 1 assertion steps)
[smoke] RESULT: ALL GREEN
```

- 93/93 步全绿，EXIT=0。
- **DEV: 1** 即 FROZENSPEAR 这一条结构性例外；已如实计入，且日志中带完整原因，未静默通过。
- 第 51 步 `PATTERNSIG|RESULT PASS` 断言通过（结构性例外不触发「新引入」红闸）。

## 6. 改动文件

- `tests/pattern_sample_run_test.gd`：结构性例外清单、判定分支、上限断言、RESULT 增加 `exempt`。
- `run_smoke.bat`：DEV 汇总计入结构性例外。
- `docs/Seek_Dead_统一设计基线与总体进度_2026-11-22.md`：§17.1 标签口径、§17.6 例外条款/表/余量、§25 裁决回填。
- `resources/patterns/sig_frozen_spear.tres`：**无净变更**（21 实验后回退 20）。

## 7. 未做

- 未改 `match_rule` / `effect_params` / `pattern_tier` / `key_paths`。
- 未改其它四条 W02 签名的 priority。
- 未改 W01 家族任何字段（CINDERCLEAVER 只记录余量）。
- 未收紧 FROZENSPEAR 的条件（等下一单裁决）。
- 未 push。
