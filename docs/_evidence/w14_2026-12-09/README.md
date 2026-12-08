# W14 · 元素防御盾验收证据（2026-12-09）

> 分支：`wip/monster-overhaul-20261207`
> 方案：`docs/元素防御盾_完整优化方案_2026-12-08.md`
> 冻结口径：`docs/全量怪物优化_W14_E0_规则冻结_2026-12-09.md`（§5.1 六条裁定）
> 纪律：不碰 W16 数值、不并行起 Godot、APPDATA 隔离、只认 RESULT 行、不改设计文档。

## 1. 套件读数

| 套件 | 文件 | 读数 |
|---|---|---|
| E1 落定顺序/状态 | `tests/element_ward_contract_test.tscn` | `E1\|RESULT PASS (checks=49 fails=0)` |
| E2 倍率/结算/账本 | `tests/element_ward_damage_test.tscn` | `E2\|RESULT PASS (checks=35 fails=0)` |
| E3 HUD/意图/归因 | `tests/element_ward_hud_test.tscn` | `E3\|RESULT PASS (checks=24 fails=0)` |
| E4 内容名单 | `tests/element_ward_content_test.tscn` | `E4\|RESULT PASS (checks=98 fails=0)` |
| E5 验收矩阵 | `tests/element_ward_acceptance_test.tscn` | `E5\|RESULT PASS (checks=34 fails=0)` |

E5 指标行（闸门步骤 113 原样打印）：

```
E5|METRIC multipliers resist=8 neutral=10 advantage=7
E5|METRIC settlement ward=ice mult=0.80 adjusted=32 blocked=20 dealt=12
E5|METRIC settlement ward=light mult=1.00 adjusted=40 blocked=20 dealt=20
E5|METRIC settlement ward=fire mult=1.25 adjusted=50 blocked=20 dealt=30
E5|METRIC survival correct_ice=25 neutral_light=12 wrong_fire=7 cap=30 shield=15
E5|METRIC multi_hit correct_dealt=6 neutral_none=0 wrong_dealt=9
```

- 5×5 攻击×守护共 25 对，全部只落在 0.80（8 对）/ 1.00（10 对）/ 1.25（7 对）。
- 固定种子实战（`seed(1401)`）：同一冰重击意图、每回合 15 盾，
  冰守护存活 25 回合 > 光守护 12 > 火守护 7；两侧都真实死亡，不是封顶同回合。
- 多段：火 double 首段 6→5 全挡，盾破后第 2 段 6 全额；错误冰守护 HP 损失 9（正确 6）。
  （`multi_hit neutral_none=0` 为占位字段，本行未单列“无守护”段；断言只消费 correct/wrong。）

## 2. 固定种子实战（真实房序，W15 冻结策略）

- 策略跑前冻结：`w14_practical_strategy.md`（复用 W15 策略，不改探针行为）。
- 命令：`tools/w15_survival_probe.tscn -- --out=res://docs/_evidence/w14_2026-12-09/practical_run --seeds=2001,2002,2003,2004,2005 --act=1 --speed=20`
- 读数：`W15SURV|SUM|act=1|n=5|dead=4|end_ge60=0|end_ratio_med=0.418`
  （`W15SURV|DONE|rows=39|acts=5|elapsed=26191ms`）

与 W15 同种子 ACT1 对照（`docs/_evidence/w15_2026-12-08/survival_results.json`）：

| seed | W15 dead | W15 end_hp | W14 dead | W14 end_hp |
|---|---|---|---|---|
| 2001 | true | 0 | true | 0 |
| 2002 | true | 0 | true | 0 |
| 2003 | true | 0 | true | 0 |
| 2004 | true | 0 | true | 0 |
| 2005 | false | 46 | false | 46 |

- 逐种子死亡数与幕终 HP **完全一致**；死亡位置同为 2001 冰封铁瓮 / 2002 酸蚀恶鬼 /
  2003 酸蚀恶鬼 / 2004 毒疫术士。未出现新的元素误杀或提前死亡房。
- 房内轨迹有差异（例如 2002 锈铁傀儡后 HP 52→45、2005 全部相同），来自元素护盾落定后
  守护倍率进入结算；最终同一房的死亡/存活判定不变。2001 冰封铁瓮 7→6 回合、
  2003 酸蚀恶鬼 10→9 回合仍为 LOST，属于错误守护（1.25）造成的效率损失，不是新增死亡。
- 结论：通用护盾与既有生存线未回归；错误元素守护是效率损失而非判死（方案 §7.4 / §12.7）。

## 3. 闸门

- `--core`（20 步，含 W14 五套件）：退出码 0；
  `SMOKE|RESULT PASS (checks=6919 total_checks=6921 fails=0 skipped=13)`；
  `LOGCHECK: OK (20 suite logs + 0 assertion steps)`；`ALL GREEN`。
- `--full`（113 步）：退出码 0；
  `SMOKE|RESULT PASS (checks=6919 total_checks=6921 fails=0 skipped=13)`；
  `LOGCHECK: OK (112 suite logs + 1 assertion steps)`；`[smoke] RESULT: ALL GREEN`。
- 新步骤 109–113 全部 `ok`，E1–E5 RESULT 行均为 PASS。
- `smoke_root` 未重定：W14 未改 `EXPECTED_CHECKS`（6919 保持）。

## 4. 范围说明

- E4 投影 v1 声明表保持为空：勇者的阴影只继承**显式声明**的攻击元素；本单不把被投影 Boss 的
  `RoomData.element` 自动推导为攻击元素（方案 §7.3，E0 §5.1）。
- 未新增独立护盾池、未给玩家固定元素、未改 W16 数值、未动设计文档。
- 未为配合系统增加指定元素盾保底/商店定向供给；通用盾仍按原规则工作。
