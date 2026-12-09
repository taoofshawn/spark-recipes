#!/usr/bin/env bash
# Verify a vendored tree: apply the site layer, commit it into a stand-in repository, then run
# upstream's own doctor, render and start plan against it.
#
#   verify-vendor.sh <vendored-tree>        # e.g. the output of closure/extract.py
#
# Run it on a node, or in WSL on the workstation: the CLI imports fcntl, so a Windows Python
# cannot run it. The stand-in repository matters — O2 and O3 only exercise their code paths when
# the tree is a subdirectory of a Git checkout, which is how the nodes deploy it.
set -euo pipefail
VENDORED=${1:?usage: verify-vendor.sh <vendored-tree>}
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-/var/tmp/vendor-verify}
TREE=deepseek-v41-flash-christopherowen/upstream

rm -rf "$WORK"
mkdir -p "$WORK/$(dirname "$TREE")"
cp -a "$VENDORED/." "$WORK/$TREE"

cd "$WORK/$TREE"
python3 "$HERE/site-values.py" config/cluster.json
python3 "$HERE/nodes-map.py" config/nodes-ring4.json
python3 "$HERE/scope-git-checks.py"
python3 "$HERE/scope-profile-path.py"

cd "$WORK"
git init -q .
git add -A .
git add -f "$TREE/config/site.json"
git -c user.email=v@x -c user.name=v commit -qm "vendored tree + site layer"

cd "$TREE"
echo "=== doctor ==="
python3 bin/spark doctor 2>&1 | tail -2
echo "=== render spark-0f0b (image + first args) ==="
python3 bin/spark render spark-0f0b 2>/dev/null | sed -n '1p' | cut -c1-240
echo "=== start plan (no --apply) ==="
python3 bin/spark --cluster-config config/cluster.json cluster start 2>&1 | sed -n '1,4p'
echo "=== tracked files / modes ==="
echo "$(git ls-files . | wc -l) files, $(git ls-files -s . | grep -c '^100755' || true) executable"
