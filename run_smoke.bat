@echo off
REM ============================================================================
REM One-click smoke entry: run all regression suites after changes.
REM Usage: run_smoke.bat [--full] [godot console exe]   (argument order does not matter)
REM   default: FAST tier (contract suites + smoke_root + steps measured <= 45s).
REM   --full:  all 95 steps. Use it before/after touching protected paths.
REM   default godot: D:\Godot\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe
REM Exit code: 0 = all green, 1 = any failure. Logs go to %TEMP%\smoke_*.log
REM Suites: L0 intent gating / L0 boss loot theme / L1 lint / L2+L3 full smoke /
REM Save safety: user:// is redirected to %TEMP%\seek_dead_smoke_appdata so no
REM             test can read or write the real lobby_data.json. Wiped each run.
REM
REM TIER RULES (2026-12-01; measured with tools\smoke_timing.ps1 - do not guess):
REM   - slow = one measured step > 45s.
REM   - FAST = every step - slow. FULL = all steps.
REM   - ALWAYS_STEPS run in BOTH tiers:
REM       * 4 = smoke_root (the only end-to-end full-run guard)
REM       * contract/invariant suites: 53,59,60,61,62,63,65,68,69,70,71,73,74,75,76
REM         Add every NEW contract suite here; they are cheap and easy to break.
REM         Step 95 is t3m0_turn_timing (planned waits + heal SFX hold guard; ~7s).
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
:parse_args
if "%~1"=="" goto args_done
if /i "%~1"=="--full" (
  set "TIER=FULL"
) else (
  set "GODOT=%~1"
)
shift
goto parse_args
:args_done

REM Measured 2026-12-01 on a full 70-step run: 4=108s 6=92s 44=99s 50=223s 64=57s.
REM Step 51 is fast but shares step 50's log (same-tier rule). Step 4 is slow but
REM stays in FAST via ALWAYS_STEPS. Keep these two lists disjoint: SKIP_COUNT
REM below subtracts every SLOW_STEPS entry.
set "SLOW_STEPS=6,44,50,51,64"
set "ALWAYS_STEPS=4,53,59,60,61,62,63,65,68,69,70,71,72,73,74,75,76,77,78,79,80,81,82,83,84,85,86,87,88,89,90,91,92,93,95"

set /a SKIP_COUNT=0
for %%S in (%SLOW_STEPS%) do set /a SKIP_COUNT+=1
set /a RUN_STEPS=95-SKIP_COUNT
set "SKIP_LIST=%SLOW_STEPS%"
if /i "%TIER%"=="FULL" (
  set /a RUN_STEPS=95
  set "SKIP_LIST="
)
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

if /i "%TIER%"=="FULL" (
  echo [smoke] TIER: FULL ^(all 95 steps^)
) else (
  echo [smoke] TIER: FAST ^(skipped slow steps: %SLOW_STEPS%^)
  echo [smoke] full gate: run_smoke.bat --full
)

call :mark START 1
echo [1/95] L0 intent act-gating regression ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/p0a_intent_act_gate_test.gd > "%TEMP%\smoke_p0a.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_p0a.log
) else (
  echo   ok
)
call :mark END 1
call :mark START 2
echo [2/95] L0 boss loot theme regression ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/p0b_boss_loot_theme_test.gd > "%TEMP%\smoke_p0b.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_p0b.log
) else (
  echo   ok
)

call :mark END 2
call :mark START 3
echo [3/95] L1 content and math lint ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/smoke_lint.gd > "%TEMP%\smoke_lint.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lint.log
) else (
  echo   ok
)

call :mark END 3
call :mark START 4
echo [4/95] L2+L3 full-run smoke and boss phase probes, about 40s ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/smoke_root.tscn > "%TEMP%\smoke_full.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_full.log
) else (
  echo   ok
)
findstr /C:"SMOKE|RESULT" "%TEMP%\smoke_full.log"

call :mark END 4
call :mark START 5
echo [5/95] T8 drop channels regression, about 60s ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t8_drops_test.tscn > "%TEMP%\smoke_t8.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t8.log
) else (
  echo   ok
)

call :mark END 5
call :want_step 6
if errorlevel 1 goto skip_6
call :mark START 6
echo [6/95] T7 acquisition weighting regression, about 60s ...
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
echo   skip (FAST): slow step; run run_smoke.bat --full
:after_6
call :mark START 7
echo [7/95] curriculum mini-mechanics regression ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/curriculum_test.tscn > "%TEMP%\smoke_curr.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_curr.log
) else (
  echo   ok
)


call :mark END 7
call :mark START 8
echo [8/95] charge gating micro-probe ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/charge_rule_test.tscn > "%TEMP%\smoke_chg.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_chg.log
) else (
  echo   ok
)

call :mark END 8
call :mark START 9
echo [9/95] M1 reward reach / prepick / collection / preview / telemetry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m1_reward_reach_test.tscn > "%TEMP%\smoke_m1.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m1.log
) else (
  echo   ok
)

call :mark END 9
call :mark START 10
echo [10/95] M2 growth / perk choices / hooks ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m2_growth_test.tscn > "%TEMP%\smoke_m2.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m2.log
) else (
  echo   ok
)

call :mark END 10
call :mark START 11
echo [11/95] M2-02 weapon mastery / imprints ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m2_weapon_test.tscn > "%TEMP%\smoke_m2w.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m2w.log
) else (
  echo   ok
)

call :mark END 11
call :mark START 12
echo [12/95] M3 entity / symbol art binding ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m3_binding_test.tscn > "%TEMP%\smoke_m3b.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m3b.log
) else (
  echo   ok
)

call :mark END 12
call :mark START 13
echo [13/95] M4-01 ACT1 demo config / whitelist / growth coverage ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m4_demo_test.tscn > "%TEMP%\smoke_m4.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m4.log
) else (
  echo   ok
)

call :mark END 13
call :mark START 14
echo [14/95] P1 reel readability presets / visual stop / buffer / telemetry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/p1_readability_test.tscn > "%TEMP%\smoke_p1.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_p1.log
) else (
  echo   ok
)

call :mark END 14
call :mark START 15
echo [15/95] M1 post-battle: same-tier loot three-choice then growth phase / queue / boss carryover ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m1_post_battle_test.tscn > "%TEMP%\smoke_m1pb.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m1pb.log
) else (
  echo   ok
)

call :mark END 15
call :mark START 16
echo [16/95] G6-01 career achievements / one-time unlock / old save ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m4_career_test.tscn > "%TEMP%\smoke_m4career.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m4career.log
) else (
  echo   ok
)

call :mark END 16
call :mark START 17
echo [17/95] G6-04 codex detail / sources / uses / mastery / imprints ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g6_codex_test.tscn > "%TEMP%\smoke_g6codex.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g6codex.log
) else (
  echo   ok
)

call :mark END 17
call :mark START 18
echo [18/95] G6-05 forge styles / 4 weapons / tradeoffs / real reel diff ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g6_forge_test.tscn > "%TEMP%\smoke_g6forge.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g6forge.log
) else (
  echo   ok
)

call :mark END 18
call :mark START 19
echo [19/95] G5 run journal / JSON + prefilled record ...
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
call :mark START 20
echo [20/95] G8 loadout screen layout / card fit / bottom bar / dialogs ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g8_loadout_layout_test.tscn > "%TEMP%\smoke_g8layout.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g8layout.log
) else (
  echo   ok
)

call :mark END 20
call :mark START 21
echo [21/95] G5 six-route slice: ACT1 core circuits / acquisition / trigger ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g5_routes_slice_test.tscn > "%TEMP%\smoke_g5routes.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g5routes.log
) else (
  echo   ok
)

call :mark END 21
call :mark START 22
echo [22/95] G7-B B1/B2 active strip-trim rules / preview = real band / per-act cap ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g7b_trim_test.tscn > "%TEMP%\smoke_g7btrim.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g7btrim.log
) else (
  echo   ok
)

call :mark END 22
call :mark START 23
echo [23/95] G8-05 shop / reward / anvil+codex / meta screen layout ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g8_screens_layout_test.tscn > "%TEMP%\smoke_g8screens.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g8screens.log
) else (
  echo   ok
)

call :mark END 23
call :mark START 24
echo [24/95] G7-C skill collection semantics (owned_skills / anvil+shop / codex) ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g7c_skills_test.tscn > "%TEMP%\smoke_g7cskills.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g7cskills.log
) else (
  echo   ok
)

call :mark END 24
call :mark START 25
echo [25/95] G7-D decision depth: situation + real counters / telemetry / elite-BOSS rhythm ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g7d_decision_test.tscn > "%TEMP%\smoke_g7ddecision.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g7ddecision.log
) else (
  echo   ok
)

call :mark END 25
call :mark START 26
echo [26/95] Normal enemy early traits / one trait each / no HP lock ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/normal_trait_test.tscn > "%TEMP%\smoke_normaltrait.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_normaltrait.log
) else (
  echo   ok
)

call :mark END 26
call :mark START 27
echo [27/95] Reel clock Step 1: continuous position / landing / fps independence / no RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/reel_clock_test.gd > "%TEMP%\smoke_reelclock.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelclock.log
) else (
  echo   ok
)

call :mark END 27
call :mark START 28
echo [28/95] Reel absorb Step 2: deferred stop / settle once / manual-auto / RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_absorb_test.tscn > "%TEMP%\smoke_reelabsorb.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelabsorb.log
) else (
  echo   ok
)

call :mark END 28
call :mark START 29
echo [29/95] Reel pacing Step 3: cruise 8-10 / cap 10-12 / auto-stop stagger / spin duration ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_pacing_test.tscn > "%TEMP%\smoke_reelpacing.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelpacing.log
) else (
  echo   ok
)

call :mark END 29
call :mark START 30
echo [30/95] Reel feedback Step 4: stop-cell pulse / tiered colors / combo cap / no input block ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_feedback_test.tscn > "%TEMP%\smoke_reelfeedback.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelfeedback.log
) else (
  echo   ok
)

call :mark END 30
call :mark START 31
echo [31/95] Step 1 shared triggers / debuffs: weak-vulnerable-corrode-drain-healblock-blind-entangle-backlash-strip / purify-cleanse split / no RNG ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/step1_module_test.tscn > "%TEMP%\smoke_step1.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_step1.log
) else (
  echo   ok
)

call :mark END 31
call :mark START 32
echo [32/95] Step 4 elite combos: per-elite pressure/recovery / D1-D4 differentiation / summaries / no HP lock ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/elite_combo_test.tscn > "%TEMP%\smoke_elitecombo.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_elitecombo.log
) else (
  echo   ok
)

call :mark END 32
call :mark START 33
echo [33/95] Step 5 boss rhythm: 13 bosses / real recovery window / act pools / shadow reconciliation ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_rhythm_test.tscn > "%TEMP%\smoke_bossrhythm.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossrhythm.log
) else (
  echo   ok
)

call :mark END 33
call :mark START 34
echo [34/95] Step 1 loot taxonomy: 200 items / families / sources / high-tier mechanics / base entries ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/item_taxonomy_test.tscn > "%TEMP%\smoke_taxonomy.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_taxonomy.log
) else (
  echo   ok
)

call :mark END 34
call :mark START 35
echo [35/95] Reel shared-symbol sources: family cell budget / full weapon icons / source damage-crit-pierce / combo charge once ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/reel_source_test.tscn > "%TEMP%\smoke_reelsource.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_reelsource.log
) else (
  echo   ok
)

call :mark END 35
call :mark START 36
echo [36/95] Weapon archetypes: source-family-element combos / light combo / heavy armor break / ranged pierce / magic charge-status ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/weapon_archetype_test.tscn > "%TEMP%\smoke_weaponarch.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_weaponarch.log
) else (
  echo   ok
)

call :mark END 36
call :mark START 37
echo [37/95] Step 2 loot frequency: rarity never changes cells / old rare-epic cap removed / infusion-strip / mastery keeps rarity ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_frequency_test.tscn > "%TEMP%\smoke_lootfreq.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootfreq.log
) else (
  echo   ok
)

call :mark END 37
call :mark START 38
echo [38/95] Step 3 loot source table and pool: per-source quality weights / legality filters / same-tier roll / RNG isolation / shop ladder ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_source_pool_test.tscn > "%TEMP%\smoke_lootpool.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootpool.log
) else (
  echo   ok
)

call :mark END 38
call :mark START 39
echo [39/95] Step 4 loot offer: exactly three same-tier options / two purposes / frozen conversions / reroll keeps quality / skip frozen ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_offer_test.tscn > "%TEMP%\smoke_lootoffer.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootoffer.log
) else (
  echo   ok
)

call :mark END 39
call :mark START 40
echo [40/95] Step 5 loot explore: chest tags / source table legality / frozen linear room items / shop category ladder ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_explore_test.tscn > "%TEMP%\smoke_lootexplore.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootexplore.log
) else (
  echo   ok
)

call :mark END 40
call :mark START 41
echo [41/95] Step 6 loot growth: duplicate weapon mastery / settle once / growth queue untouched / codex source ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_growth_test.tscn > "%TEMP%\smoke_lootgrowth.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootgrowth.log
) else (
  echo   ok
)

call :mark END 41
call :mark START 42
echo [42/95] Step 7 loot UI: four-tier labels and colors / same-tier cards / reroll / replace / defer / no double grant ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_ui_test.tscn > "%TEMP%\smoke_lootui.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootui.log
) else (
  echo   ok
)

call :mark END 42
call :mark START 43
echo [43/95] Step 8 loot balance: source distribution 10k / offer invariants / dominance / tier usability / family paths / draft policies ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/loot_balance_test.tscn > "%TEMP%\smoke_lootbal.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lootbal.log
) else (
  echo   ok
)

call :mark END 43
call :want_step 44
if errorlevel 1 goto skip_44
call :mark START 44
echo [44/95] Step 6 monster counterplay: two valid counters per pressure / 61 bare-build clears / dual builds ...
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
echo   skip (FAST): slow step; run run_smoke.bat --full
:after_44
call :mark START 45
echo [45/95] Growth loot: no direct gear / mastery-symbol-perk-hp-shield-heal / reroll cost / free skip / explore-boss items ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/growth_loot_offer_test.tscn > "%TEMP%\smoke_growthloot.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_growthloot.log
) else (
  echo   ok
)

call :mark END 45
call :mark START 46
echo [46/95] Weapon slot growth: general imprints follow slot / swap inherits / no copy / tune stays on weapon ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/weapon_slot_growth_test.tscn > "%TEMP%\smoke_slotgrowth.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_slotgrowth.log
) else (
  echo   ok
)

call :mark END 46
call :mark START 47
echo [47/95] Boss loot quality: empty-tier fallback / same-quality group / forced tier / exclude fallback / real boss entry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_loot_quality_test.tscn > "%TEMP%\smoke_bossquality.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossquality.log
) else (
  echo   ok
)

call :mark END 47
call :mark START 48
echo [48/95] Pattern system: G01-G03 / W01-W06 / T01-T03 / signatures / banner / tray / effect settlement ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_matcher_test.tscn > "%TEMP%\smoke_patternmatch.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patternmatch.log
) else (
  echo   ok
)

call :mark END 48
call :mark START 49
echo [49/95] Pattern flow baseline: stop-then-settle / no post-settle swap window / single settle entry ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_flow_test.tscn > "%TEMP%\smoke_patternflow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patternflow.log
) else (
  echo   ok
)

call :mark END 49
call :want_step 50
if errorlevel 1 goto skip_50
call :mark START 50
echo [50/95] Pattern sample run: builds x 300 rounds trigger rate / 1000-round composition rate / three enemy tiers ...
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
echo   skip (FAST): slow step; run run_smoke.bat --full
:after_50
call :want_step 51
if errorlevel 1 goto skip_51
call :mark START 51
echo [51/95] Pattern signature judgment: PATTERNSIG RESULT PASS required (out-of-band new deviation turns gate red; registered ones report only) ...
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
echo   skip (FAST): asserts step 50's log; shares its tier
:after_51
call :mark START 52
echo [52/95] Pattern reachability: 2 weapons + 1 skill + 1 charm / 12 contents real Build examples / negatives ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_reachability_test.tscn > "%TEMP%\smoke_patternreach.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patternreach.log
) else (
  echo   ok
)

call :mark END 52
call :mark START 53
echo [53/95] T3 no-status pattern contract: no rule depends on status symbols (fire batch) ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_no_status_pattern_contract_test.tscn > "%TEMP%\smoke_t3nostatus.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3nostatus.log
) else (
  echo   ok
)

call :mark END 53
call :mark START 54
echo [54/95] M-02b chapter head info: name / portrait / element / weakness disclosure ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m02b_chapter_info_test.tscn > "%TEMP%\smoke_m02binfo.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m02binfo.log
) else (
  echo   ok
)

call :mark END 54
call :mark START 55
echo [55/95] M-02b chapter flow: linear act / room count / boss match ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m02b_chapter_flow_test.tscn > "%TEMP%\smoke_m02bflow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m02bflow.log
) else (
  echo   ok
)

call :mark END 55
call :mark START 56
echo [56/95] M-02b chapter run / boss match consistency ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/m02b_chapter_run_boss_match_test.tscn > "%TEMP%\smoke_m02bmatch.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_m02bmatch.log
) else (
  echo   ok
)

call :mark END 56
call :mark START 57
echo [57/95] T19 mercy contract: per-turn gold / no jam merge / no reroll drift ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t19_mercy_contract_test.tscn > "%TEMP%\smoke_t19mercy.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t19mercy.log
) else (
  echo   ok
)

call :mark END 57
call :mark START 58
echo [58/95] G4 circuit reachability: default loadout reachable set / empty pool / why-not-triggered priority / report ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/g4_reachability_test.tscn > "%TEMP%\smoke_g4reach.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_g4reach.log
) else (
  echo   ok
)

call :mark END 58
call :mark START 59
echo [59/95] T3 no-status weapon contract: formal + archived weapons status symbols == 0 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_no_status_weapon_contract_test.tscn > "%TEMP%\smoke_t3noweapon.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3noweapon.log
) else (
  echo   ok
)

call :mark END 59
call :mark START 60
echo [60/95] T3-J challenge contract: MISS never reroll / active enemy-trash choice / shared free-spin budget 2 / heal once per room ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3j_challenge_contract_test.tscn > "%TEMP%\smoke_t3j.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3j.log
) else (
  echo   ok
)

call :mark END 60
call :mark START 61
echo [61/95] T3-H skill status contract: six status skills as attack cards / on-hit status once per SPIN / source-precise matching ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3h_skill_status_test.tscn > "%TEMP%\smoke_t3h.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3h.log
) else (
  echo   ok
)



call :mark END 61
call :mark START 62
echo [62/95] T3-H skill strength source key: converted skills keep own base_power / weapons keep weapon strength ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_h_skill_convert_test.tscn > "%TEMP%\smoke_t3hcvt.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3hcvt.log
) else (
  echo   ok
)
call :mark END 62
call :mark START 63
echo [63/95] T3 phase-3 ward contract: four ward symbols / zero status / shield tiers / no damage-side output ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_phase3_ward_contract_test.tscn > "%TEMP%\smoke_t3ward.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3ward.log
) else (
  echo   ok
)

call :mark END 63
call :want_step 64
if errorlevel 1 goto skip_64
call :mark START 64
echo [64/95] T3 phase-3 frequency + A/B: W01/W02/W04/W07 bands / W05 record / signatures / same-seed battle diff ...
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
echo   skip (FAST): slow step; run run_smoke.bat --full
:after_64
call :mark START 65
echo [65/95] Pattern 3-slot contract: 1x3 payline / 4-cond unreachable / [A,B,B] assignment / key whitelist / any ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/pattern_contract_3slot_test.tscn > "%TEMP%\smoke_patterncontract.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_patterncontract.log
) else (
  echo   ok
)

call :mark END 65
call :mark START 66
echo [66/95] T3-M0 presentation hook: planned before skip / hook on-off equivalence / actual+skipped accounting ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3m0_hook_equivalence_test.tscn > "%TEMP%\smoke_t3m0hook.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3m0hook.log
) else (
  echo   ok
)

call :mark END 66
call :mark START 67
echo [67/95] T3-M1 shield merge: equivalence / per-cell Debug trace / single-cell unchanged / median drop at least 50%% ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3m1_shield_merge_test.tscn > "%TEMP%\smoke_t3m1merge.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3m1merge.log
) else (
  echo   ok
)

call :mark END 67
call :mark START 68
echo [68/95] T3 frozen column contract: frozen column skipped in counts / no triple / frozen card invalid ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_frozen_column_contract_test.tscn > "%TEMP%\smoke_frozencol.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_frozencol.log
) else (
  echo   ok
)

call :mark END 68
call :mark START 69
echo [69/95] Lethal clamp: pierce and hit branches clamp enemy_hp to 0 / blood lock still floors to 1 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t0_lethal_clamp_test.tscn > "%TEMP%\smoke_lethalclamp.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lethalclamp.log
) else (
  echo   ok
)

call :mark END 69
call :mark START 70
echo [70/95] W01 status migration: pool filter / chance gate / once per spin / status off pool / W03 / P3 reconcile ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/w01_status_migration_test.tscn > "%TEMP%\smoke_w01mig.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_w01mig.log
) else (
  echo   ok
)

call :mark END 70
call :mark START 71
echo [71/95] BOSS theme pool contract: no archived weapon / counter-element weapon per boss ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_theme_pool_contract_test.tscn > "%TEMP%\smoke_bosstheme.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bosstheme.log
) else (
  echo   ok
)

call :mark END 71
call :mark START 72
echo [72/95] Shop card tooltip contract: four fields / keyboard focus / read-only ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/shop_tooltip_contract_test.tscn > "%TEMP%\smoke_shoptooltip.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_shoptooltip.log
) else (
  echo   ok
)

call :mark END 72
call :mark START 73
echo [73/95] BOSS relic ceremony contract: confirm gates grant / skip equals wear / no double grant ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_relic_ceremony_contract_test.tscn > "%TEMP%\smoke_bossceremony.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossceremony.log
) else (
  echo   ok
)

call :mark END 73
call :mark START 74
echo [74/95] Chest reveal contract: three identical frozen cells / no reroll / no RNG / single grant ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/chest_reveal_contract_test.tscn > "%TEMP%\smoke_chestreveal.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_chestreveal.log
) else (
  echo   ok
)

call :mark END 74
call :mark START 75
echo [75/95] BOSS ceremony flow (wear): real boss kill / ceremony / wear / reward screen / room flow ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_ceremony_flow_test.tscn > "%TEMP%\smoke_bossflow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossflow.log
) else (
  echo   ok
)

call :mark END 75
call :mark START 76
echo [76/95] BOSS ceremony flow (skip): cancel path equals wear, same reward screen and flow ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/boss_ceremony_flow_test.tscn -- --skip > "%TEMP%\smoke_bossflowskip.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_bossflowskip.log
) else (
  echo   ok
)

call :mark END 76
call :mark START 77
echo [77/95] D5 remaining signature contract: four signatures / unlock / match rules ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/d5_signature_contract_test.tscn > "%TEMP%\smoke_d5sig.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_d5sig.log
) else (
  echo   ok
)

call :mark END 77
call :mark START 78
echo [78/95] Stage 5 mastery and rarity: boundaries / D5 14 weapons / D7 gates / no inversion ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/stage5_mastery_rarity_test.tscn > "%TEMP%\smoke_stage5.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_stage5.log
) else (
  echo   ok
)

call :mark END 78
call :mark START 79
echo [79/95] Stage 6 flow C/D/E: U01-U05 real hands / final boss dual path / old save ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/stage6_flow_test.tscn > "%TEMP%\smoke_stage6flow.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_stage6flow.log
) else (
  echo   ok
)

call :mark END 79
call :mark START 80
echo [80/95] T3 Step 0 contract: archive and status migration preconditions ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3_step0_contract_test.tscn > "%TEMP%\smoke_t3step0.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3step0.log
) else (
  echo   ok
)

call :mark END 80
call :mark START 81
echo [81/95] Chest secrecy: reveal isolation / no reroll / no RNG leak ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t0_chest_secrecy_test.tscn > "%TEMP%\smoke_chestsecrecy.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_chestsecrecy.log
) else (
  echo   ok
)

call :mark END 81
call :mark START 82
echo [82/95] P0-FINAL lethal intercept: real final boss hit cannot bypass lethal guard ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/p0_final_lethal_intercept_test.tscn > "%TEMP%\smoke_lethalintercept.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_lethalintercept.log
) else (
  echo   ok
)

call :mark END 82
call :mark START 83
echo [83/95] Combo panel this-round source breakdown ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3c_combo_sources_test.tscn > "%TEMP%\smoke_t3ccombosrc.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3ccombosrc.log
) else (
  echo   ok
)

call :mark END 83
call :mark START 84
echo [84/95] Combo panel component structure ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3c_combo_panel_test.tscn > "%TEMP%\smoke_t3ccombopanel.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3ccombopanel.log
) else (
  echo   ok
)

call :mark END 84
call :mark START 85
echo [85/95] T3-K enemy intent readability ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3k_intent_profile_test.tscn > "%TEMP%\smoke_t3kintent.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3kintent.log
) else (
  echo   ok
)

call :mark END 85
call :mark START 86
echo [86/95] T3-L element supply L4/L5/L6/L8 ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3l_element_supply_test.tscn > "%TEMP%\smoke_t3lelem.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3lelem.log
) else (
  echo   ok
)

call :mark END 86
call :mark START 87
echo [87/95] H4 structure contract plus old save six skills ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/h4_structure_contract_test.tscn > "%TEMP%\smoke_h4struct.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_h4struct.log
) else (
  echo   ok
)

call :mark END 87
call :mark START 88
echo [88/95] Mastery channel consistency ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/mastery_channel_consistency_test.tscn > "%TEMP%\smoke_masterychan.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_masterychan.log
) else (
  echo   ok
)

call :mark END 88
call :mark START 89
echo [89/95] Circuit save roundtrip ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/save_roundtrip_test.tscn > "%TEMP%\smoke_savert.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_savert.log
) else (
  echo   ok
)

call :mark END 89
call :mark START 90
echo [90/95] Charm 14 content completion ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/charm14_content_test.tscn > "%TEMP%\smoke_charm14.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_charm14.log
) else (
  echo   ok
)

call :mark END 90
call :mark START 91
echo [91/95] T0 event cancel / abandon / payment ability ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t0_event_semantics_test.tscn > "%TEMP%\smoke_t0event.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t0event.log
) else (
  echo   ok
)

call :mark END 91
call :mark START 92
echo [92/95] T3-3B W07 combination single-variable acceptance (same-seed full settle A/B) ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3b_combination_test.tscn > "%TEMP%\smoke_t3b.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3b.log
) else (
  echo   ok
)

call :mark END 92
call :mark START 93
echo [93/95] T4 damage event queue: ledger order / lethal bar order / fixed seed ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t4_damage_queue_test.tscn > "%TEMP%\smoke_t4dq.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t4dq.log
) else (
  echo   ok
)

call :mark END 93
call :mark START 94
echo [94/95] H4 skill UI presentation contract for the six reworked skills ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/h4_skill_ui_test.tscn > "%TEMP%\smoke_h4skillui.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_h4skillui.log
) else (
  echo   ok
)

call :mark END 94

call :mark START 95
echo [95/95] T3-M0 turn timing: planned waits per turn / shield segment / heal SFX hold ...
"%GODOT%" --headless --fixed-fps 60 --path . res://tests/t3m0_turn_timing_test.tscn > "%TEMP%\smoke_t3m0timing.log" 2>&1
if errorlevel 1 (
  set FAIL=1
  echo   FAIL -- see %TEMP%\smoke_t3m0timing.log
) else (
  echo   ok
)

call :mark END 95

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
REM The step table above is the only list: ask the checker to emit this run's expected
REM logs, then hand the result straight back. No second list can drift.
set "EXPECTED_LOGS="
for /f "usebackq delims=" %%E in (`powershell -NoProfile -ExecutionPolicy Bypass -File tools\check_smoke_logs.ps1 -EmitExpected %SKIP_ARG%`) do set "EXPECTED_LOGS=%%E"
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



:want_step
REM exit 0 = run this step, exit 1 = skip it in FAST tier.
if /i "%TIER%"=="FULL" exit /b 0
echo ,%ALWAYS_STEPS%, | findstr /C:",%~1," >nul
if not errorlevel 1 exit /b 0
echo ,%SLOW_STEPS%, | findstr /C:",%~1," >nul
if not errorlevel 1 exit /b 1
exit /b 0

:mark
powershell -NoProfile -Command "Add-Content -LiteralPath '%TEMP%\smoke_timing.log' -Value ('%~1|%~2|' + (Get-Date -Format 'HH:mm:ss.fff'))"
exit /b 0
