#!/usr/bin/env python3
"""Materialise the vendored tree for one upstream pin: exact bytes, exact modes, no site layer.

The vendored tree is not a copy of the upstream repository. It is

  * the patch-series closure of the release lock (``patch_series`` of every source, followed
    through each series' ``include`` lines), plus
  * the trees the build, doctor, cluster and bench commands read, plus
  * the root files and root ``*.md`` pages.

Everything else (bench receipts under ``experiments/**/{runs,receipts,results}``, ``tests/``,
``state/``, ``site/``, ``.github/``) is left behind: nothing reads it at build or serve time.

Files are streamed out with ``git archive``, so the bytes and the file modes are the pin's own
(``git am`` normalisation is not involved).

    python3 extract.py --repo upstream.git --rev spark-ds41f-1209 \\
        --lock releases/spark-ds41f-1209/upstreams.lock.json --out vendor-1209 \\
        --suites 2026-12-09-spark-ds41f-1209-tp4
"""

from __future__ import annotations

import argparse
import io
import json
import posixpath
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

# Trees read at build, doctor, cluster or bench time. ``host/recovery`` and
# ``host/kernel-memory`` (scripts/configure-swap installs its unit at serve time): the rest of
# ``host/`` is the site's own kitchen (fan control units and the like).
TREES = [
    "bin",
    "config",
    "docker",
    "docs",
    "host/kernel-memory",
    "host/recovery",
    "manifests/sources",
    "packages",
    "patches",
    "releases",
    "requirements",
    "scripts",
    "spark_ds41f",
    "experiments/2026-09-29-determinism",  # sonar.py hard-codes it for `sonar mixed`
    # 1221: the lock's patch series moved into this experiment dir, doctor validates the
    # lock's `source_manifest` there, the 1221 suites' `cluster_config` points at its
    # tp4-dev.json, and packages/spark_ds41 tests read its vllm series.
    "experiments/2026-12-18-tilelang-prefill",
]
ROOTS = ["upstreams.lock.json", "pyproject.toml", "LICENSE", ".gitignore", ".gitattributes",
         ".dockerignore"]
# `git archive` takes its paths as arguments; a Windows command line stops at 32 KB.
BATCH = 120


def git(repo: Path, *args: str, text: bool = False) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", str(repo), *args], check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=text)


def blob(repo: Path, rev: str, path: str) -> bytes:
    result = subprocess.run(["git", "-C", str(repo), "show", f"{rev}:{path}"],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if result.returncode:
        raise SystemExit(f"missing {path} at {rev}")
    return result.stdout


def names(repo: Path, rev: str, tree: str) -> list[str]:
    out = git(repo, "ls-tree", "-r", "--name-only", f"{rev}:{tree}", text=True).stdout
    return [f"{tree}/{path}" for path in out.split("\n") if path]


def closure(repo: Path, rev: str, lock_path: str) -> list[str]:
    """The release lock's patch series, followed through every ``include`` line."""
    lock = json.loads(blob(repo, rev, lock_path))
    seeds = [source["patch_series"] for source in lock["sources"].values()
             if isinstance(source, dict) and source.get("patch_series")]
    seen: set[str] = set()
    files: list[str] = []

    def walk(rel: str) -> None:
        if rel in seen:
            return
        seen.add(rel)
        text = blob(repo, rev, rel)
        files.append(rel)
        base = posixpath.dirname(rel)
        for line in text.decode().splitlines():
            entry = line.strip()
            if not entry or entry.startswith("#"):
                continue
            if entry.startswith("include "):
                walk(posixpath.normpath(posixpath.join(base, entry.split(None, 1)[1])))
            elif entry.endswith(".patch"):
                patch = posixpath.normpath(posixpath.join(base, entry))
                blob(repo, rev, patch)  # refuse a series that names a missing patch
                files.append(patch)

    for seed in seeds:
        walk(seed)
    return sorted(set(files))


def extract(archive: bytes, out: Path) -> None:
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        try:
            tar.extractall(out, filter="data")
        except TypeError:  # Python < 3.12
            tar.extractall(out)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--repo", required=True, help="bare or ordinary git clone of the pin")
    parser.add_argument("--rev", required=True, help="tag or commit to vendor")
    parser.add_argument("--lock", required=True, help="release lock path inside the revision")
    parser.add_argument("--out", required=True, help="output directory (replaced if present)")
    parser.add_argument("--suites", nargs="*", default=[],
                        help="manifests/suites/<name> directories to include")
    args = parser.parse_args()

    repo, rev, out = Path(args.repo).resolve(), args.rev, Path(args.out).resolve()
    every = {p for p in git(repo, "ls-tree", "-r", "--name-only", rev, text=True).stdout.split("\n") if p}

    wanted: list[str] = []
    for tree in TREES:
        wanted.extend(names(repo, rev, tree))
    for suite in args.suites:
        wanted.extend(names(repo, rev, f"manifests/suites/{suite}"))
    wanted.extend(p for p in every if "/" in p and p.startswith("manifests/suites/")
                  and p.split("/")[2] in args.suites)
    wanted.extend(ROOTS)
    wanted.extend(path for path in every if "/" not in path and path.endswith(".md"))
    wanted.extend(closure(repo, rev, args.lock))

    missing = sorted(set(wanted) - every)
    if missing:
        raise SystemExit("not in the revision: " + ", ".join(missing))
    wanted = sorted(set(wanted))

    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    for start in range(0, len(wanted), BATCH):
        extract(git(repo, "archive", "--format=tar", rev, "--", *wanted[start:start + BATCH]).stdout, out)

    files = [p for p in out.rglob("*") if p.is_file()]
    modes = git(repo, "ls-tree", "-r", rev, text=True).stdout
    executable = sorted(line.split("\t", 1)[1] for line in modes.splitlines()
                        if line.startswith("100755") and line.split("\t", 1)[1] in set(wanted))
    print(f"{rev}: {len(files)} files, "
          f"{sum(p.stat().st_size for p in files) / 1e6:.1f} MB, "
          f"{len(executable)} executable")
    for path in executable:
        print("   x", path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
