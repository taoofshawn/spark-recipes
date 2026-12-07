#!/usr/bin/env bash
# Verify a vendored tree produced by vendor.sh: apply the site layer, commit into a stand-in
# repo, then run upstream's own doctor / doctor --live / cluster start plan / render.
# Needs the four patch scripts in /tmp (site-values, nodes-map, scope-git-checks, scope-profile-path).
set -euo pipefail
VENDORED=${1:-/tmp/vendor-out}
rm -rf /tmp/vcheck
mkdir -p /tmp/vcheck/deepseek-v41-flash-christopherowen
cp -a "$VENDORED" /tmp/vcheck/deepseek-v41-flash-christopherowen/upstream
cd /tmp/vcheck/deepseek-v41-flash-christopherowen/upstream
python3 /tmp/site-values.py config/cluster.json
python3 /tmp/nodes-map.py config/nodes-ring4.json
printf '{\n  "shape": "tp4-ring-4k"\n}\n' > config/site.json
python3 /tmp/scope-git-checks.py
python3 /tmp/scope-profile-path.py
cd /tmp/vcheck
git init -q .
git add -A .
git add -f deepseek-v41-flash-christopherowen/upstream/config/site.json
git -c user.email=v@x -c user.name=v commit -qm "recipe: vendored spark-ds41f-1120 + site layer"
cd deepseek-v41-flash-christopherowen/upstream
echo "=== doctor ==="
python3 bin/spark doctor 2>&1 | tail -2
echo "=== doctor --live ==="
python3 bin/spark doctor --live 2>&1 | tail -1
echo "=== cluster start (plan) ==="
python3 bin/spark cluster start 2>&1 | sed -n '1,4p'
echo "=== render: socket/HCA/GID ==="
python3 bin/spark render spark-0f0b 2>/dev/null | grep -oE "NCCL_IB_HCA=[^ ]*|NCCL_SOCKET_IFNAME=[^ ]*|NCCL_IB_GID_INDEX=[^ ]*" | sort -u
echo "=== tracked files / bytes ==="
git ls-files . | wc -l
du -sh .
