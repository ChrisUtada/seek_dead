#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W12 阶段二：合并分步测量结果。

用法：
  python tools/w12_merge_results.py --base <results.json> --out <merged.json> \
      <override1.json> [<override2.json> ...]

按 (monster, seed, ruler) 覆盖：override 里出现的行替换 base 中的同名行，
未出现的行原样保留。用于“复测某一组怪物后并回整幕读数”。
"""
import argparse
import json
import sys


def key(row):
    return (row.get("monster"), row.get("seed"), row.get("ruler"))


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("overrides", nargs="+")
    args = ap.parse_args()

    base = load(args.base)
    rows = {(r["monster"], r["seed"], r.get("ruler")): r for r in base["rows"]}
    before = len(rows)

    for path in args.overrides:
        ov = load(path)
        replaced = added = 0
        for r in ov["rows"]:
            k = key(r)
            if k in rows:
                replaced += 1
            else:
                added += 1
            rows[k] = r
        print("[merge] %s: replaced=%d added=%d" % (path, replaced, added))

    base["rows"] = sorted(
        rows.values(),
        key=lambda r: (r.get("act", 0), r.get("kind", ""), r.get("monster", ""), r.get("seed", 0)),
    )
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(base, f, ensure_ascii=False, indent=1)
    print("[merge] rows %d -> %d, wrote %s" % (before, len(base["rows"]), args.out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
