"""Render available receipts into the Actions job summary; never promote a model."""
import json
import os
from pathlib import Path
import sys

root = Path(sys.argv[1])
lines = ["# VTX synthetic canard laboratory", "",
         "Numerical reference only; no flight or physical validation. No deployment.", ""]
for name in ("fixture.json", "canard_candidate.json"):
    path = root / name
    lines.append("## " + name)
    if not path.exists():
        lines.extend(["Receipt not generated; inspect earlier job steps.", ""])
        continue
    r = json.loads(path.read_text())
    h = r["holdout"]
    lines += [f"Reference: {r['reference']}; status: {r['status']}",
              f"Holdout points: {h['count']}; interpolation gate: {h['numerical_gate_pass']}",
              "", "| Coefficient | Maximum absolute error | Proposed limit |",
              "|---|---:|---:|"]
    for k, m in h["metrics"].items():
        lines.append(f"| {k} | {m['max_abs_error']:.6g} | {m['proposed_max_abs_error']:.6g} |")
    lines += ["", "Promotion: not permitted.", ""]
with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
