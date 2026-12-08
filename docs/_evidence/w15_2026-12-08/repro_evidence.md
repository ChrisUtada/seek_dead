# W15 · A2 同种子跨进程复现

日期：2026-12-09
夹具：`tools/w15_survival_probe.gd`，种子 2001–2002 × 3 幕 = 6 幕跑。

两次**独立进程**（相同参数、相同种子、不同输出目录）：

```powershell
& $godot --headless --fixed-fps 60 --path . res://tools/w15_survival_probe.tscn -- `
    --out=res://docs/_evidence/w15_2026-12-08/_repro1 --seeds=2001,2002 --speed=20
& $godot --headless --fixed-fps 60 --path . res://tools/w15_survival_probe.tscn -- `
    --out=res://docs/_evidence/w15_2026-12-08/_repro2 --seeds=2001,2002 --speed=20
```

读数（两次均 `rows=44 acts=6`）：

```
W15SURV|DONE|rows=44|acts=6|elapsed=15152ms
W15SURV|DONE|rows=44|acts=6|elapsed=15188ms
```

逐条比较：

```
rows equal True 44 44
acts equal True 6 6
```

结论：每房派生种子重钉随机流的夹具满足同种子跨进程复现；两次进程内随机流历史不影响读数。
