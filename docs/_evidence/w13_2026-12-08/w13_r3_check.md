# W13-C2 · R3 复核证据

日期：2026-12-08

## 1. 静态：61 只的循环最长连续非攻击拍

- 数据：`tests/data/w13_band_final.json`（61 行；`勇者的阴影` 无固定 `intent_cycle`）
- 直接攻击意图：`attack` / `heavy` / `double`；其余计为非攻击
- 结果：60 条循环中，最长连续非攻击拍 = **1**（42 条为 0，19 条为 1，0 条 ≥2）
- 结论：任何循环本身都不会触及 `max_non_attack_streak=2` 的强制改写阈值。

## 2. 端到端：smoke_root 25 房全流程

- 运行：`Godot --headless --fixed-fps 60 --path . res://tests/smoke_root.tscn`
- 结果：`SMOKE|RESULT PASS (checks=6919 total_checks=6921 fails=0 skipped=13)`
- 日志中 `⏱ 连续干扰上限：本回合强制直接攻击` 出现次数：**0**

## 3. 结论

`max_non_attack_streak=2` 是运行时约束（允许 2 连，第 3 拍强制直接攻击），
W0 §6 第 8 条的「连续两拍各带一类干扰」是统计项。两者不矛盾；
W13 复核为 0，维持统计项，不另加硬拦截（R3 销项）。
