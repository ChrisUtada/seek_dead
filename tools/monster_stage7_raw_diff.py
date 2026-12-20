#!/usr/bin/env python3
"""阶段 7 · 新旧 raw 差异清单（旧阶段 6 raw 只读归档 vs 阶段 7 唯一干净 raw）。

逐文件、逐场 (config_id,node,ria,seed) 比对全部字段；输出 JSON（每 config 每文件的变化场次、
字段计数、hero/manic 明细、旧→新样本）供回报引用。只读，不修改 raw。
"""
import argparse
import json
from collections import Counter, defaultdict
from pathlib import Path

BUILDS = ["s3", "s4", "initial", "burst", "defense", "floor"]
CALIBERS = ["god", "real"]


def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))


def key(r):
    return (r["config_id"], int(r["node"]), int(r["ria"]), int(r["seed"]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old-raw", required=True)
    ap.add_argument("--new-raw", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    files = {}
    by_config = defaultdict(lambda: {"rows_changed": 0, "fields": Counter(), "per_file": {}})
    details = defaultdict(list)
    total_rows = total_same = total_changed = total_only_old = total_only_new = 0
    for b in BUILDS:
        for c in CALIBERS:
            fn = "%s_%s_actall.json" % (b, c)
            old = load(Path(args.old_raw) / fn)
            new = load(Path(args.new_raw) / fn)
            om = {key(r): r for r in old["rows"]}
            nm = {key(r): r for r in new["rows"]}
            same = changed = only_old = only_new = 0
            for k in sorted(set(om) | set(nm)):
                if k not in nm:
                    only_old += 1
                    continue
                if k not in om:
                    only_new += 1
                    continue
                if om[k] == nm[k]:
                    same += 1
                    continue
                changed += 1
                cid = k[0]
                keys = sorted(kk for kk in set(om[k]) | set(nm[k]) if om[k].get(kk) != nm[k].get(kk))
                by_config[cid]["rows_changed"] += 1
                by_config[cid]["fields"].update(keys)
                by_config[cid]["per_file"].setdefault(fn, 0)
                by_config[cid]["per_file"][fn] += 1
                if cid in ("hero_shadow", "manic_elementalist"):
                    details[cid].append({
                        "file": fn, "seed": k[3], "node": k[1], "ria": k[2],
                        "fields": {kk: {"old": om[k].get(kk), "new": nm[k].get(kk)} for kk in keys},
                    })
            files[fn] = {"rows_old": len(om), "rows_new": len(nm), "same": same, "changed": changed,
                         "only_old": only_old, "only_new": only_new}
            total_rows += len(nm)
            total_same += same
            total_changed += changed
            total_only_old += only_old
            total_only_new += only_new
    out = {
        "stage": 7,
        "old_raw": args.old_raw.replace("\\", "/"),
        "new_raw": args.new_raw.replace("\\", "/"),
        "files": files,
        "totals": {"rows_new": total_rows, "same": total_same, "changed": total_changed,
                   "only_old": total_only_old, "only_new": total_only_new},
        "configs_changed": {
            cid: {"rows_changed": v["rows_changed"], "fields": dict(v["fields"].most_common()),
                  "per_file": v["per_file"]}
            for cid, v in sorted(by_config.items())
        },
        "hero_manic_details": {"hero_shadow": details.get("hero_shadow", []),
                               "manic_elementalist": details.get("manic_elementalist", [])},
    }
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(out, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("STAGE7RAWDIFF|rows_new=%d|same=%d|changed=%d|only_old=%d|only_new=%d|configs_changed=%d" % (
        total_rows, total_same, total_changed, total_only_old, total_only_new, len(by_config)))
    for fn in sorted(files):
        f = files[fn]
        print("STAGE7RAWDIFF|FILE|%s|same=%d|changed=%d|only_old=%d|only_new=%d" % (
            fn, f["same"], f["changed"], f["only_old"], f["only_new"]))
    for cid, v in sorted(by_config.items()):
        print("STAGE7RAWDIFF|CONFIG|%s|rows_changed=%d|fields=%s|files=%s" % (
            cid, v["rows_changed"], json.dumps(dict(v["fields"].most_common()), ensure_ascii=False),
            json.dumps(v["per_file"], ensure_ascii=False)))
    print("STAGE7RAWDIFF|RESULT PASS")


if __name__ == "__main__":
    main()
