# W11b F4 分段验收证据（2026-12-08）

- 分支：`wip/monster-overhaul-20261207`，F4 工作树（HEAD `e36ab759` + F4 改动）。
- 方式：**分段验收（非单进程 `--full`）**。23 个前台小批，每批 1–7 步串行；
  每步一个独立 Godot 进程，独立 `APPDATA`（`%TEMP%\sd_seg_appdata_<步>`），
  日志 `%TEMP%\seg_<步>.log`。每批结束立即把该步尾部与读数归档到本目录。
- 原因：16GB 机器上单进程 `--full` 在 44/50 步 OOM；`--quick` 也曾被系统低内存回收。
- 覆盖：**108/108，缺步 0**。
  - `seg_<步>.txt`：107 份（每份含 step/scene、exit、耗时、RESULT 行、日志尾部 30 行）。
  - `seg_51_replay_on_seg_50.log`：第 51 步在 50 的日志上复放 `findstr` 的记录。
  - `SUMMARY.txt`：按步排序的读数汇总。
- 与 `run_smoke.bat` 的差异仅两处命令参数（均按原样复刻）：
  第 19 步 `-- --runlog`；第 76 步 `-- --skip`。
- 关键读数：
  - 第 4 步 `SMOKE|RESULT PASS (checks=2570 total_checks=2572 fails=0 skipped=13)`
  - 第 50 步 `PATTERNSAMPLE 81` / `PATTERNSAMPLE_B 6` / `PATTERNSIG 8 (in_band=8 out_of_band=0 exempt=0)`，`DEV: 0`
  - 第 108 步 `W11F|RESULT PASS (checks=127 fails=0)`
