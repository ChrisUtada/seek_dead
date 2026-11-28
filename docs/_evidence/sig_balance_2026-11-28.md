# 火系签名条件平衡实测（2026-11-28）

口径：官方门禁 `tests/pattern_sample_run_test.tscn`（`FREQ_SEEDS = 20261115..20261119`，
`STATS_ROUNDS = 1200`，全局 `seed(20261115)`）。签名验收带 15%–25%。
本文件只记录候选条件数组与官方 `PATTERNSIG` 原始行，不放全量日志。

## 条件记号

- A = `{"symbol_category":"flame","kind":"damage","source_kind":"weapon"}`
- B = `{"kind":"damage","source_element":"fire"}`
- C = `{"source_kind":"weapon"}`
- E = `{"sym":"res://resources/symbols/flame_special.tres"}`
- F = `{"any":true}`（任意合法牌，不是通用匹配运算符）

## 官方基线（未改条件，HEAD b22c960）

```
PATTERNSIG|SIG_W01_FIRESWORD|触发率 27.3%
PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 8.6%
```

## F1′：火焰剑 → `{"all": [A, B, B]}`

文件：`resources/patterns/sig_fire_sword.tres`（仅临时改 `match_rule`，测后已还原）。

```
match_rule = {"all": [
  {"symbol_category": "flame", "kind": "damage", "source_kind": "weapon"},
  {"kind": "damage", "source_element": "fire"},
  {"kind": "damage", "source_element": "fire"}
]}
```

原始行：

```
PATTERNSIG|SIG_W01_FIRESWORD|触发率 7.8%|每 12.90 回合|种子 6.8%/7.8%/6.8%/9.2%/8.2%
PATTERNSIG|SIG_W01_FIRESWORD|越界-既有偏差（15%–25%）
PATTERNSIG|RESULT DEVIATION (checks=2 in_band=0 out_of_band=2)
```

结论：7.8% < 15%，**越界，拒绝采用**。按任务约定立即停止，未测试焚世法杖
S1 `[E,B,B]` / S2′ `[E,B,F]`，`sig_fire_sword.tres` 已还原为基线条件，
本轮不提交任何 `match_rule` 改动，等待下一轮裁决。

## 未测候选（因 F1′ 越界而按规则停止）

- 焚世法杖 S1：`{"all": [E, B, B]}`
- 焚世法杖 S2′：`{"all": [E, B, F]}`（仅当 S1 < 15% 时才测）
