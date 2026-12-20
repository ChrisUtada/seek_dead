#!/usr/bin/env python3
"""阶段 7 · 探针隔离验证：每个 config 单独进程跑，与 61 全量唯一 raw 逐场逐字段比对。

对 6 构筑 × god/real × 61 config = 732 个独立任务：
  · 每个任务用全新进程 + 独立 APPDATA/TEMP，只带 --config=<cid> 运行 monster_baseline_probe；
  · 将单独跑出的每一行（node/ria/seed 全部字段，含 turns/terminal/intent_seq/net_hp_loss/phases 等）
    与阶段 7 全量 raw 中同一 config 的行集合逐字段比较；
  · 目标：单独跑与 61 全量跑完全一致（证明每 config 从干净 run 状态起跑，无跨配置残留）。
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

BUILDS = ["s3", "s4", "initial", "burst", "defense", "floor"]
CALIBERS = ["god", "real"]


def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))


def row_key(r):
    return (int(r["node"]), int(r["ria"]), int(r["seed"]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", required=True)
    ap.add_argument("--project", default=".")
    ap.add_argument("--manifest", default="res://docs/_evidence/monster_stage7_2026-12-20/manifest.json")
    ap.add_argument("--raw", default="docs/_evidence/monster_stage7_2026-12-20/raw")
    ap.add_argument("--work-dir", default=".tmp_s7/iso_verify")
    ap.add_argument("--jobs", type=int, default=12)
    ap.add_argument("--timeout", type=int, default=1200)
    ap.add_argument("--out", default="docs/_evidence/monster_stage7_2026-12-20/isolation_verify.json")
    args = ap.parse_args()

    project = Path(args.project).resolve()
    raw_dir = Path(args.raw)
    if not raw_dir.is_absolute():
        raw_dir = project / raw_dir
    work = Path(args.work_dir)
    if not work.is_absolute():
        work = project / work
    out_json = Path(args.out)
    if not out_json.is_absolute():
        out_json = project / out_json
    work.mkdir(parents=True, exist_ok=True)
    work_res = str(work.relative_to(project)).replace("\\", "/") if work.is_relative_to(project) else str(work)

    m = load(project / "docs/_evidence/monster_stage7_2026-12-20/manifest.json")
    configs = [r["config_id"] for r in m["rows"]]
    assert len(configs) == 61, "manifest 61 configs"

    full = {}
    for b in BUILDS:
        for c in CALIBERS:
            d = load(raw_dir / ("%s_%s_actall.json" % (b, c)))
            by_cfg = {}
            for r in d["rows"]:
                by_cfg.setdefault(r["config_id"], []).append(r)
            full[(b, c)] = {cid: sorted(rows, key=row_key) for cid, rows in by_cfg.items()}

    tasks = [(b, c, cid) for b in BUILDS for c in CALIBERS for cid in configs]
    lock = threading.Lock()
    done = 0
    t0 = time.time()

    def run_task(task):
        b, c, cid = task
        tag = "%s_%s_%s" % (b, c, cid)
        app = work / ("app_" + tag)
        tmp = work / ("tmp_" + tag)
        out_rel = "%s/out/%s" % (work_res, tag)
        out_abs = work / "out" / tag
        for p in (app, tmp, out_abs):
            p.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ)
        env.pop("SEEK_DEAD_LEGACY_NODES", None)
        env["APPDATA"] = str(app)
        env["TEMP"] = str(tmp)
        env["TMP"] = str(tmp)
        god = "1" if c == "god" else "0"
        cmd = [args.godot, "--headless", "--fixed-fps", "60", "--path", str(project),
               "res://tools/monster_baseline_probe.tscn", "--",
               "--out=res://" + out_rel,
               "--manifest=" + args.manifest,
               "--build=" + b, "--god=" + god, "--config=" + cid]
        try:
            proc = subprocess.run(cmd, cwd=str(project), env=env, capture_output=True,
                                  text=True, encoding="utf-8", errors="replace", timeout=args.timeout)
        except subprocess.TimeoutExpired:
            return {"build": b, "caliber": c, "config_id": cid, "ok": False, "error": "TIMEOUT",
                    "expected_rows": len(full[(b, c)][cid]), "actual_rows": 0, "mismatches": []}
        outp = out_abs / ("%s_%s_actall.json" % (b, c))
        res = {"build": b, "caliber": c, "config_id": cid,
               "expected_rows": len(full[(b, c)][cid]), "actual_rows": 0, "mismatches": []}
        if proc.returncode != 0 or not outp.exists():
            res.update({"ok": False, "error": "rc=%s exists=%s stderr=%s" % (
                proc.returncode, outp.exists(), (proc.stderr or "")[-500:])})
            return res
        got = load(outp)["rows"]
        res["actual_rows"] = len(got)
        exp = full[(b, c)][cid]
        exp_by = {row_key(r): r for r in exp}
        got_by = {row_key(r): r for r in got}
        mism = []
        for key in sorted(set(exp_by) | set(got_by)):
            if key not in exp_by:
                mism.append({"key": list(key), "why": "extra_in_standalone"})
            elif key not in got_by:
                mism.append({"key": list(key), "why": "missing_in_standalone"})
            elif exp_by[key] != got_by[key]:
                keys = sorted(k for k in set(exp_by[key]) | set(got_by[key]) if exp_by[key].get(k) != got_by[key].get(k))
                mism.append({"key": list(key), "why": "field_diff",
                             "fields": {k: {"full": exp_by[key].get(k), "standalone": got_by[key].get(k)}
                                        for k in keys[:12]}})
        # 清理该任务独立存档目录（保持磁盘小；结果已写入内存）
        for p in (app, tmp):
            shutil.rmtree(p, ignore_errors=True)
        res["mismatches"] = mism[:20]
        res["ok"] = len(mism) == 0
        return res

    results = []
    failures = []
    with ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = {ex.submit(run_task, t): t for t in tasks}
        for fut in as_completed(futs):
            res = fut.result()
            with lock:
                results.append(res)
                done += 1
                if not res["ok"]:
                    failures.append(res)
                if done % 50 == 0 or done == len(tasks):
                    print("STAGE7ISO|progress %d/%d matched=%d mismatched=%d elapsed=%ds" % (
                        done, len(tasks), sum(1 for r in results if r["ok"]),
                        sum(1 for r in results if not r["ok"]), int(time.time() - t0)), flush=True)

    results.sort(key=lambda r: (BUILDS.index(r["build"]), CALIBERS.index(r["caliber"]), r["config_id"]))
    total_rows = sum(r["expected_rows"] for r in results)
    matched_rows = sum(r["expected_rows"] for r in results if r["ok"])
    per_file = {}
    for b in BUILDS:
        for c in CALIBERS:
            rs = [r for r in results if r["build"] == b and r["caliber"] == c]
            per_file["%s_%s" % (b, c)] = {
                "configs": len(rs), "tasks_ok": sum(1 for r in rs if r["ok"]),
                "rows": sum(r["expected_rows"] for r in rs),
                "rows_matched": sum(r["expected_rows"] for r in rs if r["ok"]),
            }
    out = {
        "stage": 7,
        "date": "2026-12-20",
        "goal": "每个 config 单独进程单独跑与 61 全量唯一 raw 逐场逐字段一致（无跨配置残留）",
        "project": str(project), "manifest": args.manifest, "raw": str(raw_dir),
        "tasks_total": len(tasks), "tasks_ok": sum(1 for r in results if r["ok"]),
        "tasks_failed": len(failures),
        "configs": 61, "builds": BUILDS, "calibers": CALIBERS,
        "rows_total": total_rows, "rows_matched": matched_rows,
        "rows_mismatched": total_rows - matched_rows,
        "per_file": per_file,
        "elapsed_sec": int(time.time() - t0),
        "results": results,
    }
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(out, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    for f in per_file:
        print("STAGE7ISO|FILE|%s|configs=%d|tasks_ok=%d|rows=%d|matched=%d" % (
            f, per_file[f]["configs"], per_file[f]["tasks_ok"], per_file[f]["rows"], per_file[f]["rows_matched"]))
    if failures:
        for r in failures[:20]:
            print("STAGE7ISO|FAIL|%s|%s|%s|expected=%d|actual=%d|err=%s|mism=%s" % (
                r["build"], r["caliber"], r["config_id"], r["expected_rows"], r["actual_rows"],
                r.get("error", ""), json.dumps(r.get("mismatches", [])[:2], ensure_ascii=False)))
        print("STAGE7ISO|RESULT FAIL (tasks=%d failed=%d)" % (len(tasks), len(failures)))
        raise SystemExit(1)
    print("STAGE7ISO|RESULT PASS (files=12 configs=61 tasks=%d rows=%d matched=%d elapsed=%ds)" % (
        len(tasks), total_rows, matched_rows, out["elapsed_sec"]))


if __name__ == "__main__":
    main()
