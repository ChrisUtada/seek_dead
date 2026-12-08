# W15 · Run D 墙钟证据（smoke_root 单跑）

日期：2026-12-09（跨午夜）
命令（APPDATA 隔离；单进程，不并行）：

```powershell
& $godot --headless --fixed-fps 60 --path . res://tests/smoke_root.tscn
```

- 开始：`2026-12-08T23:56:51.5843406+08:00`
- 结束：`2026-12-09T00:02:13.5532070+08:00`
- 墙钟：**321,955 ms ≈ 322 s**
- 退出码：0

原始行：

```
PASS  Run D 房数常量 = 25（实测 25）
PASS  Run D 到达 ACT3 常规 BOSS（≥房 24；实测 ACT3 房25，WON_GAME，已胜25房）
PASS  Run D 会通关的 bot 打穿整局（terminal=WON_GAME @ 已胜25房）
PASS  Run D 回合常量 = 483（实测 483；漂移即红）
SMOKE|RESULT PASS (checks=6919 total_checks=6921 fails=0 skipped=13)
```

## 结论

Run D 实测 25 房 / 483 回合 / `WON_GAME` / checks 6919。322 s < 900 s，
现 `DEADLINE_MS=1,800,000`（1800 s）相对实测为 **5.59×**，满足「≥2× 余量」。
本单不改 `DEADLINE_MS`、不改回合常量。
