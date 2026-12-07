#!/usr/bin/env bash
# Build the closure-only vendored tree of christopherowen/spark-ds41f at spark-ds41f-1120.
# Run ON A LINUX NODE (git + python3). Output: <out>/ = 1,099 files / ~22 MB, no .git.
# usage: vendor.sh [out-dir] [optional: include-docs include-sonar-corpus]
set -euo pipefail
OUT="${1:-/tmp/vendor-out}"
INCLUDE_DOCS="${2:-yes}"
INCLUDE_CORPUS="${3:-yes}"
PIN=d3d40d941f2752fea95aa770eb10d41b5ad5aa1a
WORK=$(mktemp -d /tmp/ds41f-vendor.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

git clone -q --filter=blob:none --no-checkout --depth 1 --branch spark-ds41f-1120 \
  https://github.com/christopherowen/spark-ds41f.git "$WORK/repo"
cd "$WORK/repo"
test "$(git rev-parse HEAD)" = "$PIN" || { echo "pin moved: $(git rev-parse HEAD)" >&2; exit 1; }

# The patch-series closure: 5 seeds from the release lock, followed through `include` lines.
python3 - "$WORK/closure.txt" <<'PY'
import json, posixpath, subprocess, sys
def show(p):
    r = subprocess.run(["git", "show", f"HEAD:{p}"], capture_output=True)
    return None if r.returncode else r.stdout
lock = json.loads(show("releases/spark-ds41f-1120/upstreams.lock.json"))
seeds = [s["patch_series"] for s in lock["sources"].values()
         if isinstance(s, dict) and s.get("patch_series")]
seen, files = set(), []
def walk(rel):
    if rel in seen:
        return
    seen.add(rel)
    text = show(rel)
    if text is None:
        sys.exit(f"missing series {rel}")
    files.append(rel)
    base = posixpath.dirname(rel)
    for line in text.decode("utf-8", "replace").splitlines():
        entry = line.strip()
        if not entry or entry.startswith("#"):
            continue
        if entry.startswith("include "):
            walk(posixpath.normpath(posixpath.join(base, entry.split(None, 1)[1])))
        elif entry.endswith(".patch"):
            patch = posixpath.normpath(posixpath.join(base, entry))
            if show(patch) is None:
                sys.exit(f"missing patch {patch}")
            files.append(patch)
for seed in seeds:
    walk(seed)
open(sys.argv[1], "w").write("\n".join(sorted(set(files))) + "\n")
print(f"closure: {len(set(files))} files")
PY

git sparse-checkout init --no-cone >/dev/null
{
  printf '/config/\n/docker/\n/scripts/\n/spark_ds41f/\n/bin/\n/releases/\n'
  printf '/requirements/\n/patches/\n/upstreams.lock.json\n/pyproject.toml\n/LICENSE\n'
  printf '/*.md\n/.gitignore\n/.gitattributes\n/.dockerignore\n'
  printf '/manifests/sources/\n/manifests/suites/2026-11-20-spark-ds41f-1120-tp4/\n'
  # host/recovery: scripts/host-recovery sources it; docs/setup.md stage 1 runs that script.
  printf '/host/recovery/\n'
  [ "$INCLUDE_DOCS" = yes ] && printf '/docs/\n'
  [ "$INCLUDE_CORPUS" = yes ] && printf '/experiments/2026-09-29-determinism/\n'
  cat "$WORK/closure.txt"
} > .git/info/sparse-checkout
git checkout -q
test -z "$(git status --porcelain)" || { echo "checkout is dirty" >&2; exit 1; }

# The four site patches are applied by the recipe's own scripts, not here.
rm -rf "$OUT"
mkdir -p "$OUT"
rsync -a --exclude .git ./ "$OUT"/
echo "vendored $(find "$OUT" -type f | wc -l) files, $(du -sh "$OUT" | cut -f1) -> $OUT"
