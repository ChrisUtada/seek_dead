@echo off
REM ============================================================================
REM One-click smoke entry: run all regression suites after changes.
REM Usage: run_smoke.bat [--full|--quick|--core|--since <ref>] [--release] [godot console exe]   (argument order does not matter)
REM   --release: clear SEEK_DEAD_LEGACY_NODES and run the node-mode profile.
REM              Without it the gate pins the legacy linear profile.
REM   default: FAST tier (contract suites + smoke_root + steps measured <= 45s).
REM   --full:  all 121 steps. Use it before/after touching protected paths.
REM   --core:  only CORE_STEPS (smoke_root + key contracts + ACT1M/ACT2M; ~2 min).
REM   --since <ref>: CORE_STEPS + steps whose impact_map globs match git diff <ref>.
REM            Unlisted steps always run; every skipped step prints its number + reason.
REM            The ONLY allowed skip reason is an impact-map miss (printed with step
REM            number); any manual skip is a discipline violation.
REM            `@all=` lines in impact_map.txt force a full run when shared battle core
REM            changed. select_steps.ps1 -Paths <dirs> replays a domain-only slice.
REM            cmd eats `^` as an escape character: pass the parent commit hash, or a
REM            revision expression like HEAD~1 (select_steps.ps1 resolves it via rev-parse).
REM   --quick: only ALWAYS_STEPS (contract/invariant + smoke_root; ~5 min).
REM            Step numbering and denominators stay /121 in every tier.
REM   default godot: D:\Godot\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe
REM Exit code: 0 = all green, 1 = any failure. Logs go to %TEMP%\smoke_*.log
REM Suites: L0 intent gating / L0 boss loot theme / L1 lint / L2+L3 full smoke /
REM Save safety: user:// is redirected to %TEMP%\seek_dead_smoke_appdata so no
REM             test can read or write the real lobby_data.json. Wiped each run.
REM
REM TIER RULES (2026-12-01; measured with tools\smoke_timing.ps1 - do not guess):
REM   - slow = one measured step > 45s.
REM   - FAST = every step - slow. FULL = all steps.
REM   - CORE_STEPS run in EVERY tier; --since additionally runs impact-matched steps.
REM   - ALWAYS_STEPS run in BOTH tiers:
REM       * 4 = smoke_root (the only end-to-end full-run guard)
REM       * contract/invariant suites: 53,59,60,61,62,63,65,68,69,70,71,73,74,75,76
REM         Add every NEW contract suite here; they are cheap and easy to break.
REM         Step 95 is t3m0_turn_timing (planned waits + heal SFX hold guard; ~7s).
REM         Step 96 is W1 enemy bugfix contract (10 defects / 49 assertions; ~4s).
REM         Step 97 is I7 full-flow contract (canonical freeze regen / 3-seed decoupling; 16 checks; ~8s measured).
REM         Step 98 is W2 intent director contract (cycle/whitelist/streak; 75 checks; ~6s).
REM         Step 99 is W3 light interference contract (jam/lock/scramble/steal lifecycle; ~7s).
REM         Step 100 is W4 triple/attune/confuse contract (TripleRule / detune / confuse / stack; ~5s).
REM         Step 101 is W5 self-damage audit / soft enrage / telemetry + probe / persistent HUD (~8s).
REM         Step 102 is W6 ACT1M 12 normal enemies mechanic contract (A-G groups; ~10s).
REM         Step 103 is W7 ACT2M 12 normal enemies mechanic contract (A-I groups; ~10s).
REM         Step 104 is W8 ACT3M 12 normal enemies mechanic contract (A-I groups; ~10s).
REM         Step 105 is W9 12 elites mechanic contract (A-I groups; ~10s).
REM         Step 106 is W10 9 ACT1+ACT2 bosses mechanic contract (A-G groups; ~15s).
REM         Step 107 is W11a ACT3 3 bosses mechanic contract (A/B/C/D/E/F/H/I groups; ~15s).
REM         Step 108 is W11b F1 final boss projection bag + preview (~10s).
REM         Step 109 is W14 E1 element ward landing-order contract (auto/manual/steal/detune; 49 checks; ~5s).
REM         Step 110 is W14 E2 element ward damage settlement (0.80/1.00/1.25 / pierce / multi-hit; 35 checks; ~5s).
REM         Step 111 is W14 E3 element ward HUD (badge / intent element / tooltip / breakdown; 24 checks; ~5s).
REM         Step 112 is W14 E4 element content roster (11 normals + 7 elites / bosses / projection none; 98 checks; ~6s).
REM         Step 113 is W14 E5 acceptance matrix + fixed-seed survival + multiplier recheck (~40 checks; ~6s).
REM         Step 114 is 幕间锻魂二选一 contract (chapter head block / unselected lock / 淬锋-磐岩 effects / banner / keys; ~60 checks; ~13s).
REM         Step 115 is ESC 单覆盖菜单 contract (pause invariant / queued open once / hierarchy / no prediction; 48 checks; ~8s).
REM         Step 116 is 局内存档 contract (round-trip bytes / state restore / 3-room continuity in a child process / combat ban / expired version / clear on run end; ~88 checks; ~30s).
REM         Step 117 is 房间节点状态机 contract (10 nodes/act, quotas, adaptive candidates, elite deadline, prepared fork, freeze, save); ~107 checks; ~15s.
REM         Step 118 is 节点模式完整流程 contract (switch on: incremental ROOMS, ria table, chapter order, fork reload, final boss); ~208 checks; ~20s.
REM         Step 119 is 歇路三选一 UI contract (public cards / 3-2-1 / lock / cancel / forced elite auto-enter / no leaks); ~37 checks; ~10s.
REM         Step 120 is 商店房 contract (shop room branch / frozen shelf / leave advances / no combat); ~29 checks; ~10s.
REM         --quick runs exactly ALWAYS_STEPS; it never changes step numbers or /121 denominators.
REM   - SAME-TIER RULE: an assertion step must share the tier of the step whose
REM     log it reads. Step 51 asserts on step 50's log, so 51 sits in SLOW_STEPS
REM     with 50 and is skipped together. The DEV summary also reads step 50.
REM   - Re-measure after adding steps; update SLOW_STEPS only from a timed table.
REM ============================================================================
setlocal
REM Pin the script directory BEFORE any shift: shift rotates %0..%9, so %~dp0 after
REM the parse loop points at a leftover ARGUMENT, not this script. That silently sent
REM `cd /d "%~dp0"` into the Godot folder for `run_smoke.bat --full "<godot>"`.
set "SCRIPT_DIR=%~dp0"
del /q "%TEMP%\smoke_*.log" 2>nul
del /q "%TEMP%\smoke_timing.log" 2>nul

set "GODOT="
set "TIER=FAST"
set "SINCE_REF="
REM 体验单（2026-12-11）D 组：节点模式默认在 balance_config 打开（真机走节点模式）。
REM 现有 191 个线性测试/探针仍按旧 ROOMS 口径运行；门禁用这个环境变量显式保留旧口径，
REM 节点模式由专门套件（step 118/119/120）以 node_mode_override=true 覆盖验证。
set "SEEK_DEAD_LEGACY_NODES=1"
:parse_args
if "%~1"=="" goto args_done
if /i "%~1"=="--release" (
  set "RELEASE_PROFILE=1"
  shift
  goto parse_args
)
if /i "%~1"=="--since" goto parse_since
if /i "%~1"=="--full" (
  set "TIER=FULL"
) else if /i "%~1"=="--quick" (
  set "TIER=QUICK"
) else if /i "%~1"=="--core" (
  set "TIER=CORE"
) else (
  set "GODOT=%~1"
)
shift
goto parse_args
:parse_since
set "TIER=SINCE"
shift
if "%~1"=="" goto args_done
set "SINCE_REF=%~1"
shift
goto parse_args
:args_done
if /i "%TIER%"=="SINCE" if not defined SINCE_REF (
  echo [smoke] --since requires a git ref, e.g. run_smoke.bat --since HEAD~1
  exit /b 2
)
REM 双口径：默认 legacy（SEEK_DEAD_LEGACY_NODES=1）；--release 清空该变量走节点口径。
if defined RELEASE_PROFILE set "SEEK_DEAD_LEGACY_NODES="

REM Measured 2026-12-01 on a full 70-step run: 4=108s 6=92s 44=99s 50=223s 64=57s.
REM Step 51 is fast but shares step 50's log (same-tier rule). Step 4 is slow but
REM stays in FAST via ALWAYS_STEPS. Keep these two lists disjoint: SKIP_COUNT
REM below subtracts every SLOW_STEPS entry.
REM Low-memory machines (2026-12-08): steps 44 and 50 are the two peak-memory suites
REM and were OOM-killed twice on a 16GB box. For segmented verification run them as
REM standalone Godot processes (one at a time), then replay step 51's findstr on 50's log.
set "SLOW_STEPS=6,44,50,51,64"
set "ALWAYS_STEPS=4,53,59,60,61,62,63,65,68,69,70,71,72,73,74,75,76,77,78,79,80,81,82,83,84,85,86,87,88,89,90,91,92,93,95,96,97,98,99,100,101,102,103,104,105,106,107,108,109,110,111,112,113,114,115,116,117,118,119,120,121"
REM W8 fast tier: smoke_root + key contracts + ACT1M/ACT2M/ACT3M. Always runs, in every tier.
set "CORE_STEPS=4,53,59,65,68,69,71,72,98,99,102,103,104,105,106"

set /a SKIP_COUNT=0
for %%S in (%SLOW_STEPS%) do set /a SKIP_COUNT+=1
set /a RUN_STEPS=121-SKIP_COUNT
set /a QUICK_STEPS=0
for %%S in (%ALWAYS_STEPS%) do set /a QUICK_STEPS+=1
set /a CORE_COUNT=0
for %%S in (%CORE_STEPS%) do set /a CORE_COUNT+=1
set "SKIP_LIST=%SLOW_STEPS%"
if /i "%TIER%"=="FULL" (
  set /a RUN_STEPS=121
  set "SKIP_LIST="
)
if /i "%TIER%"=="QUICK" set /a RUN_STEPS=%QUICK_STEPS%
if /i "%TIER%"=="CORE" set /a RUN_STEPS=%CORE_COUNT%
if not defined SD_SMOKE_APPDATA set "SD_SMOKE_APPDATA=%TEMP%\seek_dead_smoke_appdata"
if exist "%SD_SMOKE_APPDATA%" rmdir /s /q "%SD_SMOKE_APPDATA%" 2>nul
mkdir "%SD_SMOKE_APPDATA%" 2>nul
set "APPDATA=%SD_SMOKE_APPDATA%"
if "%GODOT%"=="" set "GODOT=D:\Godot\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe"
if not exist "%GODOT%" (
  echo [smoke] Godot exe not found: %GODOT%
  exit /b 1
)
set FAIL=0
cd /d "%SCRIPT_DIR%"
if not exist "tests\p0a_intent_act_gate_test.gd" (
  echo [smoke] WRONG WORKING DIRECTORY: %CD%
  exit /b 1
)

REM ---- CORE: skipped list = every step outside CORE_STEPS (printed in the banner) ----
if /i "%TIER%"=="CORE" for /f "usebackq delims=" %%C in (`powershell -NoProfile -Command "$c=@(%CORE_STEPS%); $s=@(); foreach($i in 1..121){ if($c -notcontains $i){$s+=$i} }; $s -join ','"`) do set "SKIP_LIST=%%C"

REM ---- SINCE: tools/select_steps.ps1 decides; skipped steps are printed with numbers ----
if /i "%TIER%"=="SINCE" (
  echo [smoke] impact selection vs %SINCE_REF% ...
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\select_steps.ps1 -SinceRef "%SINCE_REF%" -CoreSteps "%CORE_STEPS%" > "%TEMP%\smoke_select.log" 2>&1
  if errorlevel 1 (
    echo [smoke] select_steps.ps1 failed -- see %TEMP%\smoke_select.log
    goto smoke_fail
  )
  for /f "usebackq tokens=1-4 delims=|" %%A in ("%TEMP%\smoke_select.log") do (
    if /i "%%A"=="SKIPSTEP" echo   SKIP %%B %%C ^(%%D^)
    if /i "%%A"=="SELECTED" set "SELECTED_STEPS=%%B"
    if /i "%%A"=="SKIPLIST" set "SKIP_LIST=%%B"
    if /i "%%A"=="RUNCOUNT" set "RUN_STEPS=%%B"
    if /i "%%A"=="NODIFF" set "SINCE_NODIFF=1"
  )
  if defined SINCE_NODIFF (
    echo [smoke] no changes since %SINCE_REF% -- fallback to QUICK
    set "TIER=QUICK"
    set "RUN_STEPS=%QUICK_STEPS%"
    set "SKIP_LIST=%SLOW_STEPS%"
  )
  if not defined SINCE_NODIFF if not defined SELECTED_STEPS (
    echo [smoke] impact selection returned no step list -- see %TEMP%\smoke_select.log
    goto smoke_fail
  )
)

if /i "%TIER%"=="FULL" (
  echo [smoke] TIER: FULL ^(all 121 steps^)
) else if /i "%TIER%"=="QUICK" (
  echo [smoke] TIER: QUICK ^(ALWAYS_STEPS only: %QUICK_STEPS% steps^)
  echo [smoke] full gate: run_smoke.bat --full
) else if /i "%TIER%"=="CORE" (
  echo [smoke] TIER: CORE ^(CORE_STEPS only: %CORE_COUNT% steps^)
  echo [smoke] skipped: %SKIP_LIST% ^(not in CORE_STEPS^)
  echo [smoke] full gate: run_smoke.bat --full
) else if /i "%TIER%"=="SINCE" (
  echo [smoke] TIER: SINCE ^(impact selection vs %SINCE_REF%: %RUN_STEPS% steps^)
  echo [smoke] full gate: run_smoke.bat --full
) else (
  echo [smoke] TIER: FAST ^(skipped slow steps: %SLOW_STEPS%^)
  echo [smoke] full gate: run_smoke.bat --full
)

call :want_step 1
if errorlevel 1 goto skip_1
call :mark START 1
echo [1/121] L0 intent act-gating regression ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/p0a_intent_act_gate_test.gd > "%TEMP%\smoke_p0a.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_p0a.log
) else (
  echo   ok
)
call :mark END 1
goto after_1
:skip_1
echo   skip (%TIER%): step 1 not selected (reason: tier list above)
:after_1
call :want_step 2
if errorlevel 1 goto skip_2
call :mark START 2
echo [2/121] L0 boss loot theme regression ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/p0b_boss_loot_theme_test.gd > "%TEMP%\smoke_p0b.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_p0b.log
) else (
  echo   ok
)

call :mark END 2
goto after_2
:skip_2
echo   skip (%TIER%): step 2 not selected (reason: tier list above)
:after_2
call :want_step 3
if errorlevel 1 goto skip_3
call :mark START 3
echo [3/121] L1 content and math lint ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/smoke_lint.gd > "%TEMP%\smoke_lint.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lint.log
) else (
  echo   ok
)

call :mark END 3
goto after_3
:skip_3
echo   skip (%TIER%): step 3 not selected (reason: tier list above)
:after_3
call :want_step 4
if errorlevel 1 goto skip_4
call :mark START 4
echo [4/121] L2+L3 full-run smoke and boss phase probes, about 40s ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/smoke_root.tscn > "%TEMP%\smoke_full.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_full.log
) else (
  echo   ok
)
findstr /C:"SMOKE|RESULT" "%TEMP%\smoke_full.log"

call :mark END 4
goto after_4
:skip_4
echo   skip (%TIER%): step 4 not selected (reason: tier list above)
:after_4
call :want_step 5
if errorlevel 1 goto skip_5
call :mark START 5
echo [5/121] T8 drop channels regression, about 60s ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t8_drops_test.tscn > "%TEMP%\smoke_t8.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t8.log
) else (
  echo   ok
)

call :mark END 5
goto after_5
:skip_5
echo   skip (%TIER%): step 5 not selected (reason: tier list above)
:after_5
call :want_step 6
if errorlevel 1 goto skip_6
call :mark START 6
echo [6/121] T7 acquisition weighting regression, about 60s ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t7_acquisition_test.tscn > "%TEMP%\smoke_t7.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t7.log
) else (
  echo   ok
)


call :mark END 6
goto after_6
:skip_6
echo   skip (%TIER%): step 6 not selected (reason: tier list above)
:after_6
call :want_step 7
if errorlevel 1 goto skip_7
call :mark START 7
echo [7/121] curriculum mini-mechanics regression ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/curriculum_test.tscn > "%TEMP%\smoke_curr.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_curr.log
) else (
  echo   ok
)


call :mark END 7
goto after_7
:skip_7
echo   skip (%TIER%): step 7 not selected (reason: tier list above)
:after_7
call :want_step 8
if errorlevel 1 goto skip_8
call :mark START 8
echo [8/121] G03 resonance x1.15 + charge retirement guard ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/charge_rule_test.tscn > "%TEMP%\smoke_chg.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_chg.log
) else (
  echo   ok
)

call :mark END 8
goto after_8
:skip_8
echo   skip (%TIER%): step 8 not selected (reason: tier list above)
:after_8
call :want_step 9
if errorlevel 1 goto skip_9
call :mark START 9
echo [9/121] M1 reward reach / prepick / collection / preview / telemetry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m1_reward_reach_test.tscn > "%TEMP%\smoke_m1.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m1.log
) else (
  echo   ok
)

call :mark END 9
goto after_9
:skip_9
echo   skip (%TIER%): step 9 not selected (reason: tier list above)
:after_9
call :want_step 10
if errorlevel 1 goto skip_10
call :mark START 10
echo [10/121] M2 growth / perk choices / hooks ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m2_growth_test.tscn > "%TEMP%\smoke_m2.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m2.log
) else (
  echo   ok
)

call :mark END 10
goto after_10
:skip_10
echo   skip (%TIER%): step 10 not selected (reason: tier list above)
:after_10
call :want_step 11
if errorlevel 1 goto skip_11
call :mark START 11
echo [11/121] M2-02 weapon mastery / imprints ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m2_weapon_test.tscn > "%TEMP%\smoke_m2w.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m2w.log
) else (
  echo   ok
)

call :mark END 11
goto after_11
:skip_11
echo   skip (%TIER%): step 11 not selected (reason: tier list above)
:after_11
call :want_step 12
if errorlevel 1 goto skip_12
call :mark START 12
echo [12/121] M3 entity / symbol art binding ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m3_binding_test.tscn > "%TEMP%\smoke_m3b.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m3b.log
) else (
  echo   ok
)

call :mark END 12
goto after_12
:skip_12
echo   skip (%TIER%): step 12 not selected (reason: tier list above)
:after_12
call :want_step 13
if errorlevel 1 goto skip_13
call :mark START 13
echo [13/121] M4-01 ACT1 demo config / whitelist / growth coverage ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m4_demo_test.tscn > "%TEMP%\smoke_m4.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m4.log
) else (
  echo   ok
)

call :mark END 13
goto after_13
:skip_13
echo   skip (%TIER%): step 13 not selected (reason: tier list above)
:after_13
call :want_step 14
if errorlevel 1 goto skip_14
call :mark START 14
echo [14/121] P1 reel readability presets / visual stop / buffer / telemetry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/p1_readability_test.tscn > "%TEMP%\smoke_p1.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_p1.log
) else (
  echo   ok
)

call :mark END 14
goto after_14
:skip_14
echo   skip (%TIER%): step 14 not selected (reason: tier list above)
:after_14
call :want_step 15
if errorlevel 1 goto skip_15
call :mark START 15
echo [15/121] M1 post-battle: same-tier loot three-choice then growth phase / queue / boss carryover ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m1_post_battle_test.tscn > "%TEMP%\smoke_m1pb.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m1pb.log
) else (
  echo   ok
)

call :mark END 15
goto after_15
:skip_15
echo   skip (%TIER%): step 15 not selected (reason: tier list above)
:after_15
call :want_step 16
if errorlevel 1 goto skip_16
call :mark START 16
echo [16/121] G6-01 career achievements / one-time unlock / old save ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m4_career_test.tscn > "%TEMP%\smoke_m4career.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m4career.log
) else (
  echo   ok
)

call :mark END 16
goto after_16
:skip_16
echo   skip (%TIER%): step 16 not selected (reason: tier list above)
:after_16
call :want_step 17
if errorlevel 1 goto skip_17
call :mark START 17
echo [17/121] G6-04 codex detail / sources / uses / mastery / imprints ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g6_codex_test.tscn > "%TEMP%\smoke_g6codex.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g6codex.log
) else (
  echo   ok
)

call :mark END 17
goto after_17
:skip_17
echo   skip (%TIER%): step 17 not selected (reason: tier list above)
:after_17
call :want_step 18
if errorlevel 1 goto skip_18
call :mark START 18
echo [18/121] G6-05 forge styles / 4 weapons / tradeoffs / real reel diff ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g6_forge_test.tscn > "%TEMP%\smoke_g6forge.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g6forge.log
) else (
  echo   ok
)

call :mark END 18
goto after_18
:skip_18
echo   skip (%TIER%): step 18 not selected (reason: tier list above)
:after_18
call :want_step 19
if errorlevel 1 goto skip_19
call :mark START 19
echo [19/121] G5 run journal / JSON + prefilled record ...
REM Needs --runlog because the journal only writes files in the export build or with this flag;
REM user:// is redirected to %TEMP% at the top, so nothing here can touch the real save.
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g5_journal_test.tscn -- --runlog > "%TEMP%\smoke_g5journal.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g5journal.log
) else (
  echo   ok
)
call :mark END 19
goto after_19
:skip_19
echo   skip (%TIER%): step 19 not selected (reason: tier list above)
:after_19
call :want_step 20
if errorlevel 1 goto skip_20
call :mark START 20
echo [20/121] G8 loadout screen layout / card fit / bottom bar / dialogs ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g8_loadout_layout_test.tscn > "%TEMP%\smoke_g8layout.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g8layout.log
) else (
  echo   ok
)

call :mark END 20
goto after_20
:skip_20
echo   skip (%TIER%): step 20 not selected (reason: tier list above)
:after_20
call :want_step 21
if errorlevel 1 goto skip_21
call :mark START 21
echo [21/121] G5 six-route slice: ACT1 core circuits / acquisition / trigger ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g5_routes_slice_test.tscn > "%TEMP%\smoke_g5routes.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g5routes.log
) else (
  echo   ok
)

call :mark END 21
goto after_21
:skip_21
echo   skip (%TIER%): step 21 not selected (reason: tier list above)
:after_21
call :want_step 22
if errorlevel 1 goto skip_22
call :mark START 22
echo [22/121] G7-B B1/B2 active strip-trim rules / preview = real band / per-act cap ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g7b_trim_test.tscn > "%TEMP%\smoke_g7btrim.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g7btrim.log
) else (
  echo   ok
)

call :mark END 22
goto after_22
:skip_22
echo   skip (%TIER%): step 22 not selected (reason: tier list above)
:after_22
call :want_step 23
if errorlevel 1 goto skip_23
call :mark START 23
echo [23/121] G8-05 shop / reward / anvil+codex / meta screen layout ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g8_screens_layout_test.tscn > "%TEMP%\smoke_g8screens.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g8screens.log
) else (
  echo   ok
)

call :mark END 23
goto after_23
:skip_23
echo   skip (%TIER%): step 23 not selected (reason: tier list above)
:after_23
call :want_step 24
if errorlevel 1 goto skip_24
call :mark START 24
echo [24/121] G7-C skill collection semantics (owned_skills / anvil+shop / codex) ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g7c_skills_test.tscn > "%TEMP%\smoke_g7cskills.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g7cskills.log
) else (
  echo   ok
)

call :mark END 24
goto after_24
:skip_24
echo   skip (%TIER%): step 24 not selected (reason: tier list above)
:after_24
call :want_step 25
if errorlevel 1 goto skip_25
call :mark START 25
echo [25/121] G7-D decision depth: situation + real counters / telemetry / elite-BOSS rhythm ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g7d_decision_test.tscn > "%TEMP%\smoke_g7ddecision.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g7ddecision.log
) else (
  echo   ok
)

call :mark END 25
goto after_25
:skip_25
echo   skip (%TIER%): step 25 not selected (reason: tier list above)
:after_25
call :want_step 26
if errorlevel 1 goto skip_26
call :mark START 26
echo [26/121] Normal enemy early traits / one trait each / no HP lock ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/normal_trait_test.tscn > "%TEMP%\smoke_normaltrait.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_normaltrait.log
) else (
  echo   ok
)

call :mark END 26
goto after_26
:skip_26
echo   skip (%TIER%): step 26 not selected (reason: tier list above)
:after_26
call :want_step 27
if errorlevel 1 goto skip_27
call :mark START 27
echo [27/121] Reel clock Step 1: continuous position / landing / fps independence / no RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/reel_clock_test.gd > "%TEMP%\smoke_reelclock.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelclock.log
) else (
  echo   ok
)

call :mark END 27
goto after_27
:skip_27
echo   skip (%TIER%): step 27 not selected (reason: tier list above)
:after_27
call :want_step 28
if errorlevel 1 goto skip_28
call :mark START 28
echo [28/121] Reel absorb Step 2: deferred stop / settle once / manual-auto / RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_absorb_test.tscn > "%TEMP%\smoke_reelabsorb.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelabsorb.log
) else (
  echo   ok
)

call :mark END 28
goto after_28
:skip_28
echo   skip (%TIER%): step 28 not selected (reason: tier list above)
:after_28
call :want_step 29
if errorlevel 1 goto skip_29
call :mark START 29
echo [29/121] Reel pacing Step 3: cruise 8-10 / cap 10-12 / auto-stop stagger / spin duration ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_pacing_test.tscn > "%TEMP%\smoke_reelpacing.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelpacing.log
) else (
  echo   ok
)

call :mark END 29
goto after_29
:skip_29
echo   skip (%TIER%): step 29 not selected (reason: tier list above)
:after_29
call :want_step 30
if errorlevel 1 goto skip_30
call :mark START 30
echo [30/121] Reel feedback Step 4: stop-cell pulse / tiered colors / combo cap / no input block ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_feedback_test.tscn > "%TEMP%\smoke_reelfeedback.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelfeedback.log
) else (
  echo   ok
)

call :mark END 30
goto after_30
:skip_30
echo   skip (%TIER%): step 30 not selected (reason: tier list above)
:after_30
call :want_step 31
if errorlevel 1 goto skip_31
call :mark START 31
echo [31/121] Step 1 shared triggers / debuffs: weak-vulnerable-corrode-drain-healblock-blind-entangle-backlash-strip / purify-cleanse split / no RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/step1_module_test.tscn > "%TEMP%\smoke_step1.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_step1.log
) else (
  echo   ok
)

call :mark END 31
goto after_31
:skip_31
echo   skip (%TIER%): step 31 not selected (reason: tier list above)
:after_31
call :want_step 32
if errorlevel 1 goto skip_32
call :mark START 32
echo [32/121] Step 4 elite combos: per-elite pressure/recovery / D1-D4 differentiation / summaries / no HP lock ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/elite_combo_test.tscn > "%TEMP%\smoke_elitecombo.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_elitecombo.log
) else (
  echo   ok
)

call :mark END 32
goto after_32
:skip_32
echo   skip (%TIER%): step 32 not selected (reason: tier list above)
:after_32
call :want_step 33
if errorlevel 1 goto skip_33
call :mark START 33
echo [33/121] Step 5 boss rhythm: 13 bosses / real recovery window / act pools / shadow reconciliation ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_rhythm_test.tscn > "%TEMP%\smoke_bossrhythm.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossrhythm.log
) else (
  echo   ok
)

call :mark END 33
goto after_33
:skip_33
echo   skip (%TIER%): step 33 not selected (reason: tier list above)
:after_33
call :want_step 34
if errorlevel 1 goto skip_34
call :mark START 34
echo [34/121] Step 1 loot taxonomy: 200 items / families / sources / high-tier mechanics / base entries ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/item_taxonomy_test.tscn > "%TEMP%\smoke_taxonomy.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_taxonomy.log
) else (
  echo   ok
)

call :mark END 34
goto after_34
:skip_34
echo   skip (%TIER%): step 34 not selected (reason: tier list above)
:after_34
call :want_step 35
if errorlevel 1 goto skip_35
call :mark START 35
echo [35/121] Reel shared-symbol sources: family cell budget / full weapon icons / source damage-crit-pierce / combo charge once ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_source_test.tscn > "%TEMP%\smoke_reelsource.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelsource.log
) else (
  echo   ok
)

call :mark END 35
goto after_35
:skip_35
echo   skip (%TIER%): step 35 not selected (reason: tier list above)
:after_35
call :want_step 36
if errorlevel 1 goto skip_36
call :mark START 36
echo [36/121] Weapon archetypes: source-family-element combos / light combo / heavy armor break / ranged pierce / magic charge-status ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/weapon_archetype_test.tscn > "%TEMP%\smoke_weaponarch.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_weaponarch.log
) else (
  echo   ok
)

call :mark END 36
goto after_36
:skip_36
echo   skip (%TIER%): step 36 not selected (reason: tier list above)
:after_36
call :want_step 37
if errorlevel 1 goto skip_37
call :mark START 37
echo [37/121] Step 2 loot frequency: rarity never changes cells / old rare-epic cap removed / infusion-strip / mastery keeps rarity ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_frequency_test.tscn > "%TEMP%\smoke_lootfreq.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootfreq.log
) else (
  echo   ok
)

call :mark END 37
goto after_37
:skip_37
echo   skip (%TIER%): step 37 not selected (reason: tier list above)
:after_37
call :want_step 38
if errorlevel 1 goto skip_38
call :mark START 38
echo [38/121] Step 3 loot source table and pool: per-source quality weights / legality filters / same-tier roll / RNG isolation / shop ladder ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_source_pool_test.tscn > "%TEMP%\smoke_lootpool.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootpool.log
) else (
  echo   ok
)

call :mark END 38
goto after_38
:skip_38
echo   skip (%TIER%): step 38 not selected (reason: tier list above)
:after_38
call :want_step 39
if errorlevel 1 goto skip_39
call :mark START 39
echo [39/121] Step 4 loot offer: exactly three same-tier options / two purposes / frozen conversions / reroll keeps quality / skip frozen ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_offer_test.tscn > "%TEMP%\smoke_lootoffer.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootoffer.log
) else (
  echo   ok
)

call :mark END 39
goto after_39
:skip_39
echo   skip (%TIER%): step 39 not selected (reason: tier list above)
:after_39
call :want_step 40
if errorlevel 1 goto skip_40
call :mark START 40
echo [40/121] Step 5 loot explore: chest tags / source table legality / frozen linear room items / shop category ladder ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_explore_test.tscn > "%TEMP%\smoke_lootexplore.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootexplore.log
) else (
  echo   ok
)

call :mark END 40
goto after_40
:skip_40
echo   skip (%TIER%): step 40 not selected (reason: tier list above)
:after_40
call :want_step 41
if errorlevel 1 goto skip_41
call :mark START 41
echo [41/121] Step 6 loot growth: duplicate weapon mastery / settle once / growth queue untouched / codex source ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_growth_test.tscn > "%TEMP%\smoke_lootgrowth.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootgrowth.log
) else (
  echo   ok
)

call :mark END 41
goto after_41
:skip_41
echo   skip (%TIER%): step 41 not selected (reason: tier list above)
:after_41
call :want_step 42
if errorlevel 1 goto skip_42
call :mark START 42
echo [42/121] Step 7 loot UI: four-tier labels and colors / same-tier cards / reroll / replace / defer / no double grant ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_ui_test.tscn > "%TEMP%\smoke_lootui.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootui.log
) else (
  echo   ok
)

call :mark END 42
goto after_42
:skip_42
echo   skip (%TIER%): step 42 not selected (reason: tier list above)
:after_42
call :want_step 43
if errorlevel 1 goto skip_43
call :mark START 43
echo [43/121] Step 8 loot balance: source distribution 10k / offer invariants / dominance / tier usability / family paths / draft policies ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_balance_test.tscn > "%TEMP%\smoke_lootbal.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootbal.log
) else (
  echo   ok
)

call :mark END 43
goto after_43
:skip_43
echo   skip (%TIER%): step 43 not selected (reason: tier list above)
:after_43
call :want_step 44
if errorlevel 1 goto skip_44
call :mark START 44
echo [44/121] Step 6 monster counterplay: two valid counters per pressure / 61 bare-build clears / dual builds ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/counterplay_test.tscn > "%TEMP%\smoke_counterplay.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_counterplay.log
) else (
  echo   ok
)

call :mark END 44
goto after_44
:skip_44
echo   skip (%TIER%): step 44 not selected (reason: tier list above)
:after_44
call :want_step 45
if errorlevel 1 goto skip_45
call :mark START 45
echo [45/121] Growth loot: no direct gear / mastery-symbol-perk-hp-shield-heal / reroll cost / free skip / explore-boss items ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/growth_loot_offer_test.tscn > "%TEMP%\smoke_growthloot.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_growthloot.log
) else (
  echo   ok
)

call :mark END 45
goto after_45
:skip_45
echo   skip (%TIER%): step 45 not selected (reason: tier list above)
:after_45
call :want_step 46
if errorlevel 1 goto skip_46
call :mark START 46
echo [46/121] Weapon slot growth: general imprints follow slot / swap inherits / no copy / tune stays on weapon ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/weapon_slot_growth_test.tscn > "%TEMP%\smoke_slotgrowth.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_slotgrowth.log
) else (
  echo   ok
)

call :mark END 46
goto after_46
:skip_46
echo   skip (%TIER%): step 46 not selected (reason: tier list above)
:after_46
call :want_step 47
if errorlevel 1 goto skip_47
call :mark START 47
echo [47/121] Boss loot quality: empty-tier fallback / same-quality group / forced tier / exclude fallback / real boss entry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_loot_quality_test.tscn > "%TEMP%\smoke_bossquality.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossquality.log
) else (
  echo   ok
)

call :mark END 47
goto after_47
:skip_47
echo   skip (%TIER%): step 47 not selected (reason: tier list above)
:after_47
call :want_step 48
if errorlevel 1 goto skip_48
call :mark START 48
echo [48/121] Pattern system: G01-G03 / W01-W06 / T01-T03 / signatures / banner / tray / effect settlement ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_matcher_test.tscn > "%TEMP%\smoke_patternmatch.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patternmatch.log
) else (
  echo   ok
)

call :mark END 48
goto after_48
:skip_48
echo   skip (%TIER%): step 48 not selected (reason: tier list above)
:after_48
call :want_step 49
if errorlevel 1 goto skip_49
call :mark START 49
echo [49/121] Pattern flow baseline: stop-then-settle / no post-settle swap window / single settle entry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_flow_test.tscn > "%TEMP%\smoke_patternflow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patternflow.log
) else (
  echo   ok
)

call :mark END 49
goto after_49
:skip_49
echo   skip (%TIER%): step 49 not selected (reason: tier list above)
:after_49
call :want_step 50
if errorlevel 1 goto skip_50
call :mark START 50
echo [50/121] Pattern sample run: builds x 300 rounds trigger rate / 1000-round composition rate / three enemy tiers ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_sample_run_test.tscn > "%TEMP%\smoke_patternsample.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patternsample.log
) else (
  echo   ok
)

call :mark END 50
goto after_50
:skip_50
echo   skip (%TIER%): step 50 not selected (reason: tier list above)
:after_50
call :want_step 51
if errorlevel 1 goto skip_51
call :mark START 51
echo [51/121] Pattern signature judgment: PATTERNSIG RESULT PASS required (out-of-band new deviation turns gate red; registered ones report only) ...
findstr /C:"PATTERNSIG|RESULT PASS" "%TEMP%\smoke_patternsample.log" >nul 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- PATTERNSIG RESULT PASS not found; new out-of-band deviation? see %TEMP%\smoke_patternsample.log
) else (
  echo   ok
)

call :mark END 51
goto after_51
:skip_51
echo   skip (%TIER%): step 51 not selected (reason: tier list above)
:after_51
call :want_step 52
if errorlevel 1 goto skip_52
call :mark START 52
echo [52/121] Pattern reachability: 2 weapons + 1 skill + 1 charm / 12 contents real Build examples / negatives ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_reachability_test.tscn > "%TEMP%\smoke_patternreach.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patternreach.log
) else (
  echo   ok
)

call :mark END 52
goto after_52
:skip_52
echo   skip (%TIER%): step 52 not selected (reason: tier list above)
:after_52
call :want_step 53
if errorlevel 1 goto skip_53
call :mark START 53
echo [53/121] T3 no-status pattern contract: no rule depends on status symbols (fire batch) ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_no_status_pattern_contract_test.tscn > "%TEMP%\smoke_t3nostatus.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3nostatus.log
) else (
  echo   ok
)

call :mark END 53
goto after_53
:skip_53
echo   skip (%TIER%): step 53 not selected (reason: tier list above)
:after_53
call :want_step 54
if errorlevel 1 goto skip_54
call :mark START 54
echo [54/121] M-02b chapter head info: name / portrait / element / weakness disclosure ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m02b_chapter_info_test.tscn > "%TEMP%\smoke_m02binfo.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m02binfo.log
) else (
  echo   ok
)

call :mark END 54
goto after_54
:skip_54
echo   skip (%TIER%): step 54 not selected (reason: tier list above)
:after_54
call :want_step 55
if errorlevel 1 goto skip_55
call :mark START 55
echo [55/121] M-02b chapter flow: linear act / room count / boss match ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m02b_chapter_flow_test.tscn > "%TEMP%\smoke_m02bflow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m02bflow.log
) else (
  echo   ok
)

call :mark END 55
goto after_55
:skip_55
echo   skip (%TIER%): step 55 not selected (reason: tier list above)
:after_55
call :want_step 56
if errorlevel 1 goto skip_56
call :mark START 56
echo [56/121] M-02b chapter run / boss match consistency ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m02b_chapter_run_boss_match_test.tscn > "%TEMP%\smoke_m02bmatch.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m02bmatch.log
) else (
  echo   ok
)

call :mark END 56
goto after_56
:skip_56
echo   skip (%TIER%): step 56 not selected (reason: tier list above)
:after_56
call :want_step 57
if errorlevel 1 goto skip_57
call :mark START 57
echo [57/121] T19 mercy contract: per-turn gold / no jam merge / no reroll drift ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t19_mercy_contract_test.tscn > "%TEMP%\smoke_t19mercy.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t19mercy.log
) else (
  echo   ok
)

call :mark END 57
goto after_57
:skip_57
echo   skip (%TIER%): step 57 not selected (reason: tier list above)
:after_57
call :want_step 58
if errorlevel 1 goto skip_58
call :mark START 58
echo [58/121] G4 circuit reachability: default loadout reachable set / empty pool / why-not-triggered priority / report ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g4_reachability_test.tscn > "%TEMP%\smoke_g4reach.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g4reach.log
) else (
  echo   ok
)

call :mark END 58
goto after_58
:skip_58
echo   skip (%TIER%): step 58 not selected (reason: tier list above)
:after_58
call :want_step 59
if errorlevel 1 goto skip_59
call :mark START 59
echo [59/121] T3 no-status weapon contract: formal + archived weapons status symbols == 0 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_no_status_weapon_contract_test.tscn > "%TEMP%\smoke_t3noweapon.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3noweapon.log
) else (
  echo   ok
)

call :mark END 59
goto after_59
:skip_59
echo   skip (%TIER%): step 59 not selected (reason: tier list above)
:after_59
call :want_step 60
if errorlevel 1 goto skip_60
call :mark START 60
echo [60/121] T3-J challenge contract: MISS never reroll / active enemy-trash choice / shared free-spin budget 2 / heal once per room ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3j_challenge_contract_test.tscn > "%TEMP%\smoke_t3j.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3j.log
) else (
  echo   ok
)

call :mark END 60
goto after_60
:skip_60
echo   skip (%TIER%): step 60 not selected (reason: tier list above)
:after_60
call :want_step 61
if errorlevel 1 goto skip_61
call :mark START 61
echo [61/121] T3-H skill status contract: six status skills as attack cards / on-hit status once per SPIN / source-precise matching ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3h_skill_status_test.tscn > "%TEMP%\smoke_t3h.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3h.log
) else (
  echo   ok
)



call :mark END 61
goto after_61
:skip_61
echo   skip (%TIER%): step 61 not selected (reason: tier list above)
:after_61
call :want_step 62
if errorlevel 1 goto skip_62
call :mark START 62
echo [62/121] T3-H skill strength source key: converted skills keep own base_power / weapons keep weapon strength ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_h_skill_convert_test.tscn > "%TEMP%\smoke_t3hcvt.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3hcvt.log
) else (
  echo   ok
)
call :mark END 62
goto after_62
:skip_62
echo   skip (%TIER%): step 62 not selected (reason: tier list above)
:after_62
call :want_step 63
if errorlevel 1 goto skip_63
call :mark START 63
echo [63/121] T3 phase-3 ward contract: four ward symbols / zero status / shield tiers / no damage-side output ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_phase3_ward_contract_test.tscn > "%TEMP%\smoke_t3ward.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3ward.log
) else (
  echo   ok
)

call :mark END 63
goto after_63
:skip_63
echo   skip (%TIER%): step 63 not selected (reason: tier list above)
:after_63
call :want_step 64
if errorlevel 1 goto skip_64
call :mark START 64
echo [64/121] T3 phase-3 frequency + A/B: W01/W02/W04/W07 bands / W05 record / signatures / same-seed battle diff ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_phase3_freq_ab_test.tscn > "%TEMP%\smoke_t3freq.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3freq.log
) else (
  echo   ok
)

call :mark END 64
goto after_64
:skip_64
echo   skip (%TIER%): step 64 not selected (reason: tier list above)
:after_64
call :want_step 65
if errorlevel 1 goto skip_65
call :mark START 65
echo [65/121] Pattern 3-slot contract: 1x3 payline / 4-cond unreachable / [A,B,B] assignment / key whitelist / any ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_contract_3slot_test.tscn > "%TEMP%\smoke_patterncontract.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patterncontract.log
) else (
  echo   ok
)

call :mark END 65
goto after_65
:skip_65
echo   skip (%TIER%): step 65 not selected (reason: tier list above)
:after_65
call :want_step 66
if errorlevel 1 goto skip_66
call :mark START 66
echo [66/121] T3-M0 presentation hook: planned before skip / hook on-off equivalence / actual+skipped accounting ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3m0_hook_equivalence_test.tscn > "%TEMP%\smoke_t3m0hook.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3m0hook.log
) else (
  echo   ok
)

call :mark END 66
goto after_66
:skip_66
echo   skip (%TIER%): step 66 not selected (reason: tier list above)
:after_66
call :want_step 67
if errorlevel 1 goto skip_67
call :mark START 67
echo [67/121] T3-M1 shield merge: equivalence / per-cell Debug trace / single-cell unchanged / median drop at least 50%% ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3m1_shield_merge_test.tscn > "%TEMP%\smoke_t3m1merge.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3m1merge.log
) else (
  echo   ok
)

call :mark END 67
goto after_67
:skip_67
echo   skip (%TIER%): step 67 not selected (reason: tier list above)
:after_67
call :want_step 68
if errorlevel 1 goto skip_68
call :mark START 68
echo [68/121] T3 frozen column contract: frozen column skipped in counts / no triple / frozen card invalid ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_frozen_column_contract_test.tscn > "%TEMP%\smoke_frozencol.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_frozencol.log
) else (
  echo   ok
)

call :mark END 68
goto after_68
:skip_68
echo   skip (%TIER%): step 68 not selected (reason: tier list above)
:after_68
call :want_step 69
if errorlevel 1 goto skip_69
call :mark START 69
echo [69/121] Lethal clamp: pierce and hit branches clamp enemy_hp to 0 / blood lock still floors to 1 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t0_lethal_clamp_test.tscn > "%TEMP%\smoke_lethalclamp.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lethalclamp.log
) else (
  echo   ok
)

call :mark END 69
goto after_69
:skip_69
echo   skip (%TIER%): step 69 not selected (reason: tier list above)
:after_69
call :want_step 70
if errorlevel 1 goto skip_70
call :mark START 70
echo [70/121] W01 status migration: pool filter / chance gate / once per spin / status off pool / W03 / P3 reconcile ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/w01_status_migration_test.tscn > "%TEMP%\smoke_w01mig.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w01mig.log
) else (
  echo   ok
)

call :mark END 70
goto after_70
:skip_70
echo   skip (%TIER%): step 70 not selected (reason: tier list above)
:after_70
call :want_step 71
if errorlevel 1 goto skip_71
call :mark START 71
echo [71/121] BOSS theme pool contract: no archived weapon / counter-element weapon per boss ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_theme_pool_contract_test.tscn > "%TEMP%\smoke_bosstheme.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bosstheme.log
) else (
  echo   ok
)

call :mark END 71
goto after_71
:skip_71
echo   skip (%TIER%): step 71 not selected (reason: tier list above)
:after_71
call :want_step 72
if errorlevel 1 goto skip_72
call :mark START 72
echo [72/121] Shop card tooltip contract: four fields / keyboard focus / read-only ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/shop_tooltip_contract_test.tscn > "%TEMP%\smoke_shoptooltip.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_shoptooltip.log
) else (
  echo   ok
)

call :mark END 72
goto after_72
:skip_72
echo   skip (%TIER%): step 72 not selected (reason: tier list above)
:after_72
call :want_step 73
if errorlevel 1 goto skip_73
call :mark START 73
echo [73/121] BOSS relic ceremony contract: confirm gates grant / skip equals wear / no double grant ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_relic_ceremony_contract_test.tscn > "%TEMP%\smoke_bossceremony.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossceremony.log
) else (
  echo   ok
)

call :mark END 73
goto after_73
:skip_73
echo   skip (%TIER%): step 73 not selected (reason: tier list above)
:after_73
call :want_step 74
if errorlevel 1 goto skip_74
call :mark START 74
echo [74/121] Chest reveal contract: three identical frozen cells / no reroll / no RNG / single grant ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/chest_reveal_contract_test.tscn > "%TEMP%\smoke_chestreveal.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_chestreveal.log
) else (
  echo   ok
)

call :mark END 74
goto after_74
:skip_74
echo   skip (%TIER%): step 74 not selected (reason: tier list above)
:after_74
call :want_step 75
if errorlevel 1 goto skip_75
call :mark START 75
echo [75/121] BOSS ceremony flow (wear): real boss kill / ceremony / wear / reward screen / room flow ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_ceremony_flow_test.tscn > "%TEMP%\smoke_bossflow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossflow.log
) else (
  echo   ok
)

call :mark END 75
goto after_75
:skip_75
echo   skip (%TIER%): step 75 not selected (reason: tier list above)
:after_75
call :want_step 76
if errorlevel 1 goto skip_76
call :mark START 76
echo [76/121] BOSS ceremony flow (skip): cancel path equals wear, same reward screen and flow ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_ceremony_flow_test.tscn -- --skip > "%TEMP%\smoke_bossflowskip.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossflowskip.log
) else (
  echo   ok
)

call :mark END 76
goto after_76
:skip_76
echo   skip (%TIER%): step 76 not selected (reason: tier list above)
:after_76
call :want_step 77
if errorlevel 1 goto skip_77
call :mark START 77
echo [77/121] D5 remaining signature contract: four signatures / unlock / match rules ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/d5_signature_contract_test.tscn > "%TEMP%\smoke_d5sig.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_d5sig.log
) else (
  echo   ok
)

call :mark END 77
goto after_77
:skip_77
echo   skip (%TIER%): step 77 not selected (reason: tier list above)
:after_77
call :want_step 78
if errorlevel 1 goto skip_78
call :mark START 78
echo [78/121] Stage 5 mastery and rarity: boundaries / D5 14 weapons / D7 gates / no inversion ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/stage5_mastery_rarity_test.tscn > "%TEMP%\smoke_stage5.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_stage5.log
) else (
  echo   ok
)

call :mark END 78
goto after_78
:skip_78
echo   skip (%TIER%): step 78 not selected (reason: tier list above)
:after_78
call :want_step 79
if errorlevel 1 goto skip_79
call :mark START 79
echo [79/121] Stage 6 flow C/D/E: U01-U05 real hands / final boss dual path / old save ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/stage6_flow_test.tscn > "%TEMP%\smoke_stage6flow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_stage6flow.log
) else (
  echo   ok
)

call :mark END 79
goto after_79
:skip_79
echo   skip (%TIER%): step 79 not selected (reason: tier list above)
:after_79
call :want_step 80
if errorlevel 1 goto skip_80
call :mark START 80
echo [80/121] T3 Step 0 contract: archive and status migration preconditions ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_step0_contract_test.tscn > "%TEMP%\smoke_t3step0.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3step0.log
) else (
  echo   ok
)

call :mark END 80
goto after_80
:skip_80
echo   skip (%TIER%): step 80 not selected (reason: tier list above)
:after_80
call :want_step 81
if errorlevel 1 goto skip_81
call :mark START 81
echo [81/121] Chest secrecy: reveal isolation / no reroll / no RNG leak ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t0_chest_secrecy_test.tscn > "%TEMP%\smoke_chestsecrecy.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_chestsecrecy.log
) else (
  echo   ok
)

call :mark END 81
goto after_81
:skip_81
echo   skip (%TIER%): step 81 not selected (reason: tier list above)
:after_81
call :want_step 82
if errorlevel 1 goto skip_82
call :mark START 82
echo [82/121] P0-FINAL lethal intercept: real final boss hit cannot bypass lethal guard ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/p0_final_lethal_intercept_test.tscn > "%TEMP%\smoke_lethalintercept.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lethalintercept.log
) else (
  echo   ok
)

call :mark END 82
goto after_82
:skip_82
echo   skip (%TIER%): step 82 not selected (reason: tier list above)
:after_82
call :want_step 83
if errorlevel 1 goto skip_83
call :mark START 83
echo [83/121] Combo panel this-round source breakdown ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3c_combo_sources_test.tscn > "%TEMP%\smoke_t3ccombosrc.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3ccombosrc.log
) else (
  echo   ok
)

call :mark END 83
goto after_83
:skip_83
echo   skip (%TIER%): step 83 not selected (reason: tier list above)
:after_83
call :want_step 84
if errorlevel 1 goto skip_84
call :mark START 84
echo [84/121] Combo panel component structure ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3c_combo_panel_test.tscn > "%TEMP%\smoke_t3ccombopanel.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3ccombopanel.log
) else (
  echo   ok
)

call :mark END 84
goto after_84
:skip_84
echo   skip (%TIER%): step 84 not selected (reason: tier list above)
:after_84
call :want_step 85
if errorlevel 1 goto skip_85
call :mark START 85
echo [85/121] T3-K enemy intent readability ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3k_intent_profile_test.tscn > "%TEMP%\smoke_t3kintent.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3kintent.log
) else (
  echo   ok
)

call :mark END 85
goto after_85
:skip_85
echo   skip (%TIER%): step 85 not selected (reason: tier list above)
:after_85
call :want_step 86
if errorlevel 1 goto skip_86
call :mark START 86
echo [86/121] T3-L element supply L4/L5/L6/L8 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3l_element_supply_test.tscn > "%TEMP%\smoke_t3lelem.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3lelem.log
) else (
  echo   ok
)

call :mark END 86
goto after_86
:skip_86
echo   skip (%TIER%): step 86 not selected (reason: tier list above)
:after_86
call :want_step 87
if errorlevel 1 goto skip_87
call :mark START 87
echo [87/121] H4 structure contract plus old save six skills ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/h4_structure_contract_test.tscn > "%TEMP%\smoke_h4struct.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_h4struct.log
) else (
  echo   ok
)

call :mark END 87
goto after_87
:skip_87
echo   skip (%TIER%): step 87 not selected (reason: tier list above)
:after_87
call :want_step 88
if errorlevel 1 goto skip_88
call :mark START 88
echo [88/121] Mastery channel consistency ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/mastery_channel_consistency_test.tscn > "%TEMP%\smoke_masterychan.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_masterychan.log
) else (
  echo   ok
)

call :mark END 88
goto after_88
:skip_88
echo   skip (%TIER%): step 88 not selected (reason: tier list above)
:after_88
call :want_step 89
if errorlevel 1 goto skip_89
call :mark START 89
echo [89/121] Circuit save roundtrip ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/save_roundtrip_test.tscn > "%TEMP%\smoke_savert.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_savert.log
) else (
  echo   ok
)

call :mark END 89
goto after_89
:skip_89
echo   skip (%TIER%): step 89 not selected (reason: tier list above)
:after_89
call :want_step 90
if errorlevel 1 goto skip_90
call :mark START 90
echo [90/121] Charm 14 content completion ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/charm14_content_test.tscn > "%TEMP%\smoke_charm14.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_charm14.log
) else (
  echo   ok
)

call :mark END 90
goto after_90
:skip_90
echo   skip (%TIER%): step 90 not selected (reason: tier list above)
:after_90
call :want_step 91
if errorlevel 1 goto skip_91
call :mark START 91
echo [91/121] T0 event cancel / abandon / payment ability ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t0_event_semantics_test.tscn > "%TEMP%\smoke_t0event.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t0event.log
) else (
  echo   ok
)

call :mark END 91
goto after_91
:skip_91
echo   skip (%TIER%): step 91 not selected (reason: tier list above)
:after_91
call :want_step 92
if errorlevel 1 goto skip_92
call :mark START 92
echo [92/121] T3-3B W07 combination single-variable acceptance (same-seed full settle A/B) ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3b_combination_test.tscn > "%TEMP%\smoke_t3b.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3b.log
) else (
  echo   ok
)

call :mark END 92
goto after_92
:skip_92
echo   skip (%TIER%): step 92 not selected (reason: tier list above)
:after_92
call :want_step 93
if errorlevel 1 goto skip_93
call :mark START 93
echo [93/121] T4 damage event queue: ledger order / lethal bar order / fixed seed ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t4_damage_queue_test.tscn > "%TEMP%\smoke_t4dq.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t4dq.log
) else (
  echo   ok
)

call :mark END 93
goto after_93
:skip_93
echo   skip (%TIER%): step 93 not selected (reason: tier list above)
:after_93
call :want_step 94
if errorlevel 1 goto skip_94
call :mark START 94
echo [94/121] H4 skill UI presentation contract for the six reworked skills ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/h4_skill_ui_test.tscn > "%TEMP%\smoke_h4skillui.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_h4skillui.log
) else (
  echo   ok
)

call :mark END 94
goto after_94
:skip_94
echo   skip (%TIER%): step 94 not selected (reason: tier list above)
:after_94

call :want_step 95
if errorlevel 1 goto skip_95
call :mark START 95
echo [95/121] T3-M0 turn timing: planned waits per turn / shield segment / heal SFX hold ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3m0_turn_timing_test.tscn > "%TEMP%\smoke_t3m0timing.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3m0timing.log
) else (
  echo   ok
)

call :mark END 95
goto after_95
:skip_95
echo   skip (%TIER%): step 95 not selected (reason: tier list above)
:after_95

call :want_step 96
if errorlevel 1 goto skip_96
call :mark START 96
echo [96/121] W1 enemy bugfix contract: self-damage clamp / double-mult / purify pending+pollution / no phase reroll / on_hp_changed / forced attack mult / scramble / HUD real damage / declared reel ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/enemy_bugfix_contract_test.tscn > "%TEMP%\smoke_enemybugfix.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_enemybugfix.log
) else (
  echo   ok
)

call :mark END 96
goto after_96
:skip_96
echo   skip (%TIER%): step 96 not selected (reason: tier list above)
:after_96

call :want_step 97
if errorlevel 1 goto skip_97
call :mark START 97
echo [97/121] I7 full-flow contract: canonical freeze regen / 3-seed state decoupling / doc byte parity ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/i7_full_flow_test.tscn > "%TEMP%\smoke_i7.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_i7.log
) else (
  echo   ok
)

call :mark END 97
goto after_97
:skip_97
echo   skip (%TIER%): step 97 not selected (reason: tier list above)
:after_97

call :want_step 98
if errorlevel 1 goto skip_98
call :mark START 98
echo [98/121] W2 intent director contract: cycle modulo / fallback parity / forced attack streak / exemptions / whitelist / C3 fold-in / ACT1 cycles / tooltip k/n ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/intent_director_test.tscn > "%TEMP%\smoke_intentdirector.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_intentdirector.log
) else (
  echo   ok
)

call :mark END 98
goto after_98
:skip_98
echo   skip (%TIER%): step 98 not selected (reason: tier list above)
:after_98

call :want_step 99
if errorlevel 1 goto skip_99
call :mark START 99
echo [99/121] W3 light interference contract: jam/lock/scramble/steal lifecycle / lock base vs combo / steal single column / stack validation / alias parity ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/interference_contract_test.tscn > "%TEMP%\smoke_interf.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_interf.log
) else (
  echo   ok
)

call :mark END 99
goto after_99
:skip_99
echo   skip (%TIER%): step 99 not selected (reason: tier list above)
:after_99

call :want_step 100
if errorlevel 1 goto skip_100
call :mark START 100
echo [100/121] W4 triple/attune/confuse contract: TripleRule equivalence / attune detune / confuse self-damage / stack rules / 61 rooms empty ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/triple_attune_confuse_test.tscn > "%TEMP%\smoke_tconf.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_tconf.log
) else (
  echo   ok
)

call :mark END 100
goto after_100
:skip_100
echo   skip (%TIER%): step 100 not selected (reason: tier list above)
:after_100
call :want_step 101
if errorlevel 1 goto skip_101
call :mark START 101
echo [101/121] W5 self-damage audit / soft enrage / telemetry + pressure probe / persistent HUD ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/w5_contract_test.tscn > "%TEMP%\smoke_w5c.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w5c.log
) else (
  echo   ok
)

call :mark END 101
goto after_101
:skip_101
echo   skip (%TIER%): step 101 not selected (reason: tier list above)
:after_101

call :want_step 102
if errorlevel 1 goto skip_102
call :mark START 102
echo [102/121] W6 ACT1 12 normal enemies mechanic contract: trait set / first trigger / second cycle / two counters / double / no stacking / no hp lock ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/act1_mechanic_test.tscn > "%TEMP%\smoke_act1m.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_act1m.log
) else (
  echo   ok
)
findstr /C:"ACT1M|RESULT" "%TEMP%\smoke_act1m.log"

call :mark END 102
goto after_102
:skip_102
echo   skip (%TIER%): step 102 not selected (reason: tier list above)
:after_102

call :want_step 103
if errorlevel 1 goto skip_103
call :mark START 103
echo [103/121] W7 ACT2 12 normal enemies mechanic contract: cycle / first trigger / second cycle / two counters / C1 armor / R2 counter / no double interference / echo direct-only ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/act2_mechanic_test.tscn > "%TEMP%\smoke_act2m.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_act2m.log
) else (
  echo   ok
)
findstr /C:"ACT2M|RESULT" "%TEMP%\smoke_act2m.log"
findstr /C:"ACT2M|R2" "%TEMP%\smoke_act2m.log"

call :mark END 103
goto after_103
:skip_103
echo   skip (%TIER%): step 103 not selected (reason: tier list above)
:after_103

call :want_step 104
if errorlevel 1 goto skip_104
call :mark START 104
echo [104/121] W8 ACT3 12 normal enemies mechanic contract: cycle / first strike / second cycle / two counters / C1 armor / R2 counter / no double interference / echo direct-only / attune cycle-only ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/act3_mechanic_test.tscn > "%TEMP%\smoke_act3m.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_act3m.log
) else (
  echo   ok
)
findstr /C:"ACT3M|RESULT" "%TEMP%\smoke_act3m.log"
findstr /C:"ACT3M|R2" "%TEMP%\smoke_act3m.log"

call :mark END 104
goto after_104
:skip_104
echo   skip (%TIER%): step 104 not selected (reason: tier list above)
:after_104

call :want_step 105
if errorlevel 1 goto skip_105
call :mark START 105
echo [105/121] W9 12 elites mechanic contract: cycle / first trigger / second cycle / two counters / C1 armor / R2 counter / no double interference / caliber / direct-only ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/w9_elite_mechanic_test.tscn > "%TEMP%\smoke_w9m.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w9m.log
) else (
  echo   ok
)
findstr /C:"W9M|RESULT" "%TEMP%\smoke_w9m.log"
findstr /C:"W9M|R2" "%TEMP%\smoke_w9m.log"

call :mark END 105
goto after_105
:skip_105
echo   skip (%TIER%): step 105 not selected (reason: tier list above)
:after_105

call :want_step 106
if errorlevel 1 goto skip_106
call :mark START 106
echo [106/121] W10 9 ACT1+ACT2 bosses mechanic contract: cycle / first trigger / phase switch / two counters / interference wiring / R2 counter / zero RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/w10_boss_mechanic_test.tscn > "%TEMP%\smoke_w10m.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w10m.log
) else (
  echo   ok
)
findstr /C:"W10M|RESULT" "%TEMP%\smoke_w10m.log"
findstr /C:"W10M|R2" "%TEMP%\smoke_w10m.log"

call :mark END 106
goto after_106
:skip_106
echo   skip (%TIER%): step 106 not selected (reason: tier list above)
:after_106

call :want_step 107
if errorlevel 1 goto skip_107
call :mark START 107
echo [107/121] W11a ACT3 3 bosses mechanic contract: cycle / first trigger / second cycle / two counters / phase switch attacks / abyss specifics / R7+R8+R4 / P2-P3 probes ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/w11_boss_act3_test.tscn > "%TEMP%\smoke_w11m.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w11m.log
) else (
  echo   ok
)
findstr /C:"W11M|RESULT" "%TEMP%\smoke_w11m.log"
findstr /C:"W11M|R8" "%TEMP%\smoke_w11m.log"

call :mark END 107
goto after_107
:skip_107
echo   skip (%TIER%): step 107 not selected (reason: tier list above)
:after_107
call :want_step 108
if errorlevel 1 goto skip_108
call :mark START 108
echo [108/121] W11b F1 final boss projection bag + preview: same-seed sequence / no consecutive / refill / deferral / no global RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/w11_final_boss_test.tscn > "%TEMP%\smoke_w11f.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w11f.log
) else (
  echo   ok
)
findstr /C:"W11F|RESULT" "%TEMP%\smoke_w11f.log"
findstr /C:"W11F|BAG" "%TEMP%\smoke_w11f.log"

call :mark END 108
goto after_108
:skip_108
echo   skip (%TIER%): step 108 not selected (reason: tier list above)
:after_108
call :want_step 109
if errorlevel 1 goto skip_109
call :mark START 109
echo [109/121] W14 E1 element ward landing-order contract: auto/manual/steal completion / free spin / detune / projection none / lifecycle ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/element_ward_contract_test.tscn > "%TEMP%\smoke_w14_e1.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w14_e1.log
) else (
  echo   ok
)
findstr /C:"E1|RESULT" "%TEMP%\smoke_w14_e1.log"

call :mark END 109
goto after_109
:skip_109
echo   skip (%TIER%): step 109 not selected (reason: tier list above)
:after_109
call :want_step 110
if errorlevel 1 goto skip_110
call :mark START 110
echo [110/121] W14 E2 element ward damage settlement: 0.80/1.00/1.25 / single+multi segment / pierce bypass / dot-reflect excluded / ledger ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/element_ward_damage_test.tscn > "%TEMP%\smoke_w14_e2.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w14_e2.log
) else (
  echo   ok
)
findstr /C:"E2|RESULT" "%TEMP%\smoke_w14_e2.log"

call :mark END 110
goto after_110
:skip_110
echo   skip (%TIER%): step 110 not selected (reason: tier list above)
:after_110
call :want_step 111
if errorlevel 1 goto skip_111
call :mark START 111
echo [111/121] W14 E3 element ward HUD: shield badge / intent attack element / tooltip / per-segment hit breakdown ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/element_ward_hud_test.tscn > "%TEMP%\smoke_w14_e3.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w14_e3.log
) else (
  echo   ok
)
findstr /C:"E3|RESULT" "%TEMP%\smoke_w14_e3.log"

call :mark END 111
goto after_111
:skip_111
echo   skip (%TIER%): step 111 not selected (reason: tier list above)
:after_111
call :want_step 112
if errorlevel 1 goto skip_112
call :mark START 112
echo [112/121] W14 E4 element content roster: 11 normals + 7 elites heavy element beat / bosses / defense symbols / no auto-map ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/element_ward_content_test.tscn > "%TEMP%\smoke_w14_e4.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w14_e4.log
) else (
  echo   ok
)
findstr /C:"E4|RESULT" "%TEMP%\smoke_w14_e4.log"

call :mark END 112
goto after_112
:skip_112
echo   skip (%TIER%): step 112 not selected (reason: tier list above)
:after_112
call :want_step 113
if errorlevel 1 goto skip_113
call :mark START 113
echo [113/121] W14 E5 acceptance: real-room wiring / 5x5 multiplier matrix / correct-neutral-wrong survival / multi-hit / boundaries ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/element_ward_acceptance_test.tscn > "%TEMP%\smoke_w14_e5.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w14_e5.log
) else (
  echo   ok
)
findstr /C:"E5|RESULT" "%TEMP%\smoke_w14_e5.log"
findstr /C:"E5|METRIC" "%TEMP%\smoke_w14_e5.log"

call :mark END 113
goto after_113
:skip_113
echo   skip (%TIER%): step 113 not selected (reason: tier list above)
:after_113

call :want_step 114
if errorlevel 1 goto skip_114
call :mark START 114
echo [114/121] 幕间锻魂二选一契约：章节头独立块 / 未选不可关闭 / 淬锋·磐岩 / 横幅 / 跳过键收窄 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boon_choice_contract_test.tscn > "%TEMP%\smoke_boonchoice.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_boonchoice.log
) else (
  echo   ok
)
findstr /C:"BOONCHOICE|RESULT" "%TEMP%\smoke_boonchoice.log"

call :mark END 114
goto after_114
:skip_114
echo   skip (%TIER%): step 114 not selected (reason: tier list above)
:after_114

call :want_step 115
if errorlevel 1 goto skip_115
call :mark START 115
echo [115/121] ESC 单覆盖菜单契约：暂停不变量 / 旋转中排队只开一次 / 层级 / 无盘面预测 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/esc_menu_contract_test.tscn > "%TEMP%\smoke_escmenu.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_escmenu.log
) else (
  echo   ok
)
findstr /C:"ESCMENU|RESULT" "%TEMP%\smoke_escmenu.log"

call :mark END 115
goto after_115
:skip_115
echo   skip (%TIER%): step 115 not selected (reason: tier list above)
:after_115

call :want_step 116
if errorlevel 1 goto skip_116
call :mark START 116
echo [116/121] 局内存档契约：往返逐字节 / 状态恢复 / 读档+3房对照 / 战斗中禁存 / 版本过期 / 局末清理 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/run_save_contract_test.tscn > "%TEMP%\smoke_runsave.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_runsave.log
) else (
  echo   ok
)
findstr /C:"RUNSAVE|RESULT" "%TEMP%\smoke_runsave.log"

call :mark END 116
goto after_116
:skip_116
echo   skip (%TIER%): step 116 not selected (reason: tier list above)
:after_116

call :want_step 117
if errorlevel 1 goto skip_117
call :mark START 117
echo [117/121] 房间节点状态机契约：10 节点/幕 / 配额 / 自适应 / 精英强制 / 准备岔路 / 冻结 / 存档 / 开关快照 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/run_nodes_contract_test.tscn > "%TEMP%\smoke_runnodes.log" 2>&1
set RN117_RC=%ERRORLEVEL%
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/route_reel_contract_test.tscn >> "%TEMP%\smoke_runnodes.log" 2>&1
if not "%RN117_RC%"=="0" (
  set FAIL=1
  echo   FAIL run_nodes -- see %TEMP%\smoke_runnodes.log
) else if errorlevel 1 (
  set FAIL=1
  echo   FAIL route_reel -- see %TEMP%\smoke_runnodes.log
) else (
  echo   ok
)
findstr /C:"NODES|RESULT" /C:"ROUTEREEL|RESULT" "%TEMP%\smoke_runnodes.log"

call :mark END 117
goto after_117
:skip_117
echo   skip (%TIER%): step 117 not selected (reason: tier list above)
:after_117

call :want_step 118
if errorlevel 1 goto skip_118
call :mark START 118
echo [118/121] 节点模式完整流程：开关接管 ROOMS / ria 映射 / 章节头顺序 / 岔路读档 / 最终 Boss ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/node_mode_flow_contract_test.tscn > "%TEMP%\smoke_nodemode.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_nodemode.log
) else (
  echo   ok
)
findstr /C:"NODEFLOW|RESULT" "%TEMP%\smoke_nodemode.log"
findstr /C:"NODEFLOW|METRIC" "%TEMP%\smoke_nodemode.log"

call :mark END 118
goto after_118
:skip_118
echo   skip (%TIER%): step 118 not selected (reason: tier list above)
:after_118

call :want_step 119
if errorlevel 1 goto skip_119
call :mark START 119
echo [119/121] 岔路三选一 UI：公开卡面 / 3-2-1 / 锁定 / 取消不推进 / 强制精英直接进入 / 不泄露 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/node_fork_ui_contract_test.tscn > "%TEMP%\smoke_nodeforkui.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_nodeforkui.log
) else (
  echo   ok
)
findstr /C:"NODEFORKUI|RESULT" "%TEMP%\smoke_nodeforkui.log"

call :mark END 119
goto after_119
:skip_119
echo   skip (%TIER%): step 119 not selected (reason: tier list above)
:after_119

call :want_step 120
if errorlevel 1 goto skip_120
call :mark START 120
echo [120/121] 商店房：进入开货架 / 冻结货架 / 离开推进 / 无战斗 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/node_shop_room_contract_test.tscn > "%TEMP%\smoke_nodeshop.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_nodeshop.log
) else (
  echo   ok
)
findstr /C:"NODESHOP|RESULT" "%TEMP%\smoke_nodeshop.log"

call :mark END 120
goto after_120
:skip_120
echo   skip (%TIER%): step 120 not selected (reason: tier list above)
:after_120

call :want_step 121
if errorlevel 1 goto skip_121
call :mark START 121
echo [121/121] 事件 UI 契约：选项/支付/禁用原因 / 目标选择 / 取消 / 放弃 / 旧事件 / 键盘鼠标 / 不耗 RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/event_ui_contract_test.tscn > "%TEMP%\smoke_eventui.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_eventui.log
) else (
  echo   ok
)
findstr /C:"EVENTUI|RESULT" "%TEMP%\smoke_eventui.log"

call :mark END 121
goto after_121
:skip_121
echo   skip (%TIER%): step 121 not selected (reason: tier list above)
:after_121

if not exist "%TEMP%\smoke_patternsample.log" goto no_dev_summary
echo [summary] signature out-of-band count (display only, does not affect exit code) ...
powershell -NoProfile -Command "$m=[regex]::Match((Get-Content -LiteralPath '%TEMP%\smoke_patternsample.log' -Encoding UTF8 -Raw), 'PATTERNSIG\|RESULT[^\r\n]*out_of_band=(\d+)[^\r\n]*exempt=(\d+)'); if($m.Success){ $n=[int]$m.Groups[1].Value+[int]$m.Groups[2].Value; Write-Host ('[smoke] DEV: ' + $n + ' (signature out-of-band + structural exceptions)') } else { Write-Host '[smoke] DEV: unknown (PATTERNSIG missing)' }"
goto dev_summary_done
:no_dev_summary
echo [summary] signature out-of-band count skipped: step 50 did not run in this tier
:dev_summary_done

echo [logcheck] whitelist scan: only this run's expected step logs, missing log = FAIL ...
set "SKIP_ARG="
REM Quote the step list: inside `for /f ... in (`cmd`)` an unquoted "6,44,50,51,64"
REM is cut at the comma by cmd's parser, so the checker saw a truncated/empty
REM argument and -EmitExpected returned nothing -> FAST always failed logcheck.
if defined SKIP_LIST set "SKIP_ARG=-SkipSteps "%SKIP_LIST%""
set "QUICK_ARG="
if /i "%TIER%"=="QUICK" set "QUICK_ARG=-TierQuick"
REM The step table above is the only list: ask the checker to emit this run's expected
REM logs, then hand the result straight back. No second list can drift.
set "EXPECTED_LOGS="
for /f "usebackq delims=" %%E in (`powershell -NoProfile -ExecutionPolicy Bypass -File tools\check_smoke_logs.ps1 -EmitExpected %SKIP_ARG% %QUICK_ARG%`) do set "EXPECTED_LOGS=%%E"
if not defined EXPECTED_LOGS (
  set FAIL=1
  echo   FAIL -- cannot derive expected logs from the step table
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\check_smoke_logs.ps1 -LogDir "%TEMP%" -ExpectedLogs "%EXPECTED_LOGS%" -TotalSteps %RUN_STEPS%
  if errorlevel 1 (
    set FAIL=1
    echo   FAIL -- SCRIPT ERROR / RESULT FAIL / missing expected log, see above
  )
)

REM B3: advisory only, never changes the exit code.
if /i "%TIER%"=="FAST" powershell -NoProfile -ExecutionPolicy Bypass -File tools\smoke_tier_guard.ps1 -Check

if "%FAIL%"=="1" (
  echo [smoke] RESULT: FAIL
  exit /b 1
)
if /i "%TIER%"=="FULL" powershell -NoProfile -ExecutionPolicy Bypass -File tools\smoke_tier_guard.ps1 -Record
echo [smoke] RESULT: ALL GREEN
exit /b 0

:smoke_fail
REM exit /b inside a variable-condition block can lose its code in cmd; goto is reliable.
exit /b 1


:want_step
REM exit 0 = run this step, exit 1 = skip it in this tier.
if /i "%TIER%"=="FULL" exit /b 0
if /i "%TIER%"=="CORE" (
  echo ,%CORE_STEPS%, | findstr /C:",%~1," >nul
  if not errorlevel 1 exit /b 0
  exit /b 1
)
if /i "%TIER%"=="SINCE" (
  echo ,%SELECTED_STEPS%, | findstr /C:",%~1," >nul
  if not errorlevel 1 exit /b 0
  exit /b 1
)
if /i "%TIER%"=="QUICK" (
  echo ,%ALWAYS_STEPS%, | findstr /C:",%~1," >nul
  if not errorlevel 1 exit /b 0
  exit /b 1
)
echo ,%ALWAYS_STEPS%, | findstr /C:",%~1," >nul
if not errorlevel 1 exit /b 0
echo ,%SLOW_STEPS%, | findstr /C:",%~1," >nul
if not errorlevel 1 exit /b 1
exit /b 0

:mark
powershell -NoProfile -Command "Add-Content -LiteralPath '%TEMP%\smoke_timing.log' -Value ('%~1|%~2|' + (Get-Date -Format 'HH:mm:ss.fff'))"
exit /b 0
