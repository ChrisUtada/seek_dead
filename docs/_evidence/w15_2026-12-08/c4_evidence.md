# W15 · C4 反向证据（W11M 单跑）

日期：2026-12-09
被测：`tests/w11_boss_act3_test.gd` H R7（Run D 种子 404 房序列常量）
命令（APPDATA 隔离；单进程，不并行）：

```powershell
& $godot --headless --fixed-fps 60 --path . res://tests/w11_boss_act3_test.tscn
```

## 1. 临时改错 → 必须红

临时把 `_check(run.size() == 25, ...)` 改为 `== 24`（消息同步改 24）。**改动未提交**，跑完立即还原。

原始行：

```
FAIL  H R7 Run D 种子 404 房序列 = 24（实测 25）
W11M|RESULT FAIL (checks=137 fails=1)
```

退出码 1。

## 2. 还原 → 必须绿

还原为 `== 25` / 消息 25，再次单跑。

原始行：

```
W11M|R7|behavior=build_run_seed404|rooms=25|act_counts={ 1: 8, 2: 8, 3: 9 }|act3_boss=true|last_final=true|turns_guard=smoke_root RunD
W11M|RESULT PASS (checks=137 fails=0)
```

退出码 0。

## 结论

C4 成立：断言对房数漂移敏感（24 → 红），还原后同一套件全绿（137/0）。临时改动未进入提交。
