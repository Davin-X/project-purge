#!/usr/bin/env python3
"""Benchmark a read-only scan of disposable synthetic projects."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser()
parser.add_argument("binary", type=Path)
parser.add_argument("--projects", type=int, default=50)
parser.add_argument("--files", type=int, default=200)
parser.add_argument("--runs", type=int, default=3)
args = parser.parse_args()
if min(args.projects, args.files, args.runs) < 1:
    parser.error("Counts must be positive")

with tempfile.TemporaryDirectory(prefix="project-purge-bench-") as root:
    for project in range(args.projects):
        folder = Path(root) / str(project) / "node_modules"
        folder.mkdir(parents=True)
        (folder.parent / "package.json").write_text("{}")
        for index in range(args.files):
            (folder / f"{index}.js").write_text("export default 42")
    durations = []
    for _ in range(args.runs):
        start = time.monotonic()
        data = subprocess.check_output([args.binary.resolve(), "--scan", "--root", root, "--json"])
        durations.append(time.monotonic() - start)
        report = json.loads(data)
        assert len(report["items"]) == args.projects
        assert sum(item["fileCount"] for item in report["items"]) == args.projects * args.files
    print(f"{args.projects} projects, {args.projects * args.files} files, "
          f"{args.runs} runs, median {statistics.median(durations):.3f}s")
