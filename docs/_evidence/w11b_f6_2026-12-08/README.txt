W11b F6 evidence - 2026-12-08

Files:
- full_single_process.txt : one-process full gate (108/108 ALL GREEN, DEV 0, LOGCHECK OK, exit 0)
- baseline_run1.txt / baseline_run2.txt : smoke_root EXPECTED_CHECKS baseline, two independent runs
- f6_suite.txt : tests/w11b_f6_acceptance_test.tscn (D full runs / C builds / B3 no-triple), 30 checks
- audit_playthrough.txt : independent 3-seed full-playthrough audit (supplementary)
- seg_4.txt : latest step-4 archive written by tools/run_segments.ps1

Key readings:
- smoke_root: checks=2570 total_checks=2572 fails=0 skipped=13 (both runs identical)
- F6 suite: PASS (checks=30 fails=0); D seeds 11/22/33 all WON_GAME 25 rooms, preview 74/74
- C builds: damage/defense/heal each 5/5 P3 reconciles, replay identical
- B3: 12 invalid P3 spins -> battle continues, enemy HP unchanged (blood lock floor), no false reconcile
