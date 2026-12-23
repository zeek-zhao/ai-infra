#!/usr/bin/env python3
# scripts/mirror-collect.py --- mirror digest collect (T-1.5; last collect job)
import argparse
import glob
import json
import re
import sys

ap = argparse.ArgumentParser()
ap.add_argument("--registry", default="config/image-registry.yaml")
ap.add_argument("--results-dir", default="/tmp/digests")
args = ap.parse_args()

probed = {}
for fp in sorted(glob.glob(args.results_dir + "/*.json")):
    try:
        rows = json.load(open(fp, encoding="utf-8"))
    except Exception as exc:
        print("WARN: %s parse failed: %s" % (fp, exc), file=sys.stderr)
        continue
    for r in rows if isinstance(rows, list) else []:
        if r.get("digest", "").startswith("sha256:"):
            probed[r["name"]] = r["digest"]

text = open(args.registry, encoding="utf-8").read()
changed = 0
for short, dig in probed.items():
    name = "mirror." + short
    m = re.search(r"name: " + re.escape(name) + r",\s*source: ([^,}\s]+)", text)
    if not m:
        continue
    cur = m.group(1)
    if "@sha256:" in cur:
        new = re.sub(r"@sha256:[0-9a-f]{64}$", "@" + dig, cur)
    else:
        new = cur + "@" + dig
    if new != cur:
        text = text.replace(cur, new, 1)
        changed += 1

open(args.registry, "w", encoding="utf-8").write(text)
print("collect: rewritten %d (digest sources=%d)" % (changed, len(probed)))
