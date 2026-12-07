#!/usr/bin/env bash
# arm runner — round 2 WFE arms (handoff §1 deploy mechanics, §4 discipline).
# Run from the repo root after the arm's env keys are committed and pushed.
#
#   ./wfe-arm-run.sh <arm-label> <patched:0|1> [SPARKNET_ROCE_WFE_SLICE_US=.. SPARKNET_ROCE_WFE_DRAIN_US=..]
#
# What it does, in order: fast-forward every node checkout to the pushed commit; bin/stop.sh;
# bin/start.sh (which recreates the containers from the image, so the env is the committed one);
# for a patched arm, docker cp the patched source into each container and drop the cached .so,
# then restart all four together in worker-first order 3,2,1,0 so the ranks re-form; read the
# switch inside each container (env, source hash, the engine's own build name, roce_stat 7/8/9);
# wait out the >=30 min warm gate from engine start; check that nothing else is running on any
# node; bench; then check again and read the rest thermals.
set -uo pipefail

NODES=(spark-0f0b spark-6d14 spark-6d90 spark-6d24)          # rank 0..3
RESTART_ORDER=(spark-6d24 spark-6d90 spark-6d14 spark-0f0b)  # worker-first 3,2,1,0
GIDNET=(0x0a0a0100 0x0a0a0100 0x0a0a0300 0x0a0a0300)           # rank -> the /24 that harness reads
HASH=1fd942c1a61f1fb0                                        # sha256 of the patched source, first 16
IMAGE_SO=7bd114c95a35b6a0                                    # the image's own build, for control arms
R=deepseek-v41-flash-christopherowen
SRC=/usr/local/lib/python3.12/dist-packages/sparknet/oneshot/_roce_proxy.c

arm=${1:?arm label}; shift
patched=${1:?0 or 1}; shift
keys=$*

runner_ssh() { timeout 900 ssh -o BatchMode=yes -o ConnectTimeout=10 "$1.shawndo.intra" "${@:2}"; }
clock() { date -u +%H:%M:%S; }
secs() { local t=$(date -u +%H%M%S); echo $((10#${t:0:2}*3600 + 10#${t:2:2}*60 + 10#${t:4:2})); }

echo "== $arm ($(clock) UTC) keys: ${keys:-none} patched=$patched"
for n in "${NODES[@]}"; do
  printf '%s: %s @ %s\n' "$n" "$(runner_ssh "$n" 'git -C ~/code/spark-recipes rev-parse --abbrev-ref HEAD')" \
    "$(runner_ssh "$n" 'git -C ~/code/spark-recipes rev-parse --short HEAD')"
  runner_ssh "$n" 'git -C ~/code/spark-recipes pull --ff-only' >/dev/null 2>&1
  printf '   after pull: %s (%s)\n' "$(runner_ssh "$n" 'git -C ~/code/spark-recipes rev-parse --short HEAD')" \
    "$(runner_ssh "$n" 'git -C ~/code/spark-recipes status --porcelain --untracked-files=no | head -1; echo clean-if-empty')"
done

echo "-- stop / start"
runner_ssh spark-0f0b "cd ~/code/spark-recipes/$R && ./bin/stop.sh" 2>&1 | tail -6
runner_ssh spark-0f0b "cd ~/code/spark-recipes/$R && ./bin/start.sh" 2>&1 | tail -12

if [ "$patched" = 1 ]; then
  for n in "${NODES[@]}"; do
    # The .so cache is a host bind mount, so the glob must be expanded by a shell inside the
    # container rather than passed literally to rm.
    runner_ssh "$n" 'docker cp /tmp/wfe-arm/_roce_proxy.wfe.c spark-ds41f:'"$SRC"' && docker exec spark-ds41f sh -c "rm -f /opt/sparknet/roce/*.so; ls /opt/sparknet/roce/"' 2>&1
  done
  for n in "${RESTART_ORDER[@]}"; do runner_ssh "$n" 'docker restart spark-ds41f >/dev/null' & done; wait
fi

echo "-- readiness (polled from the head; this workstation is not on the mgmt network)"
for i in $(seq 1 120); do
  code=$(runner_ssh spark-0f0b 'curl -s -o /dev/null -w "%{http_code}" -m 5 http://10.69.43.170:8000/v1/models' 2>/dev/null) || code=000
  [ "$code" = 200 ] && break
  sleep 5
done
boot=$(secs)
echo "   api $(clock) UTC http $code after $((i*5))s; warm gate counts from here"

echo "-- engagement, read inside each container (same env, same source, the engine's own build)"
if [ "$patched" = 1 ]; then so=roce_proxy-$HASH.so; else so=roce_proxy-$IMAGE_SO.so; fi
for i in 0 1 2 3; do
  n=${NODES[$i]}
  printf '%s (rank %s): ' "$n" "$i"
  runner_ssh "$n" "docker exec spark-ds41f sh -c 'printenv | grep -E \"SPARKNET_ROCE_WFE(_SLICE_US|_DRAIN_US)?\" | tr \"\\n\" \" \"; sha256sum $SRC | cut -c1-16; ls -l --time-style=+%H:%M:%S /opt/sparknet/roce/'" 2>&1
  runner_ssh "$n" "docker cp /tmp/wfe-arm/harness.c spark-ds41f:/tmp/harness.c >/dev/null && docker exec spark-ds41f sh -c 'cd /tmp && gcc -O2 -Wall -Wextra -o harness harness.c -ldl 2>&1 | head -3; WFE_HARNESS_GIDNET=${GIDNET[$i]} WFE_HARNESS_READ_ONLY=1 ./harness /opt/sparknet/roce/$so rocep1s0f0'" 2>&1
done

boot=$(secs)
echo "-- warm gate: engine started $(clock) UTC"
rem=$((1800-($(secs)-boot)))
[ $rem -gt 0 ] && { echo "   warm wait ${rem}s"; sleep $rem; }

echo "-- pre-bench check (nothing of mine running, nothing else on the cluster)"
for n in "${NODES[@]}"; do printf '%s %s: ' "$n" "$(clock)"; runner_ssh "$n" 'ps -eo pid,etime,pcpu,comm --sort=-pcpu | head -5 | tr "\n" " "; sort -n /sys/class/thermal/thermal_zone*/temp 2>/dev/null | tail -1' 2>&1; echo; done
# Count bench processes only: pgrep on an exact process name also picks up the engine's
# multiprocessing resource_tracker, which is not a bench run.
running=$(runner_ssh spark-0f0b 'pgrep -a -x python3 | grep -c "bin/spark"')
[ "${running:-0}" -eq 0 ] || { echo "   refusing: another bench run is live on the head ($running)"; exit 1; }

echo "-- bench $arm"
runner_ssh spark-0f0b "cd ~/code/spark-recipes/$R/upstream && python3 bin/spark --cluster-config config/cluster.json bench --suites quality,decode --seed 7 --min-samples 6 --max-samples 8 --cool-below 0 --output ~/bench-r2/$arm" 2>&1 | grep -v '^WARN\|apt-get\|dkms\|update-grub\|memory-saver' | tail -45

echo "-- post-bench check + rest thermals"
for n in "${NODES[@]}"; do printf '%s: ' "$n"; runner_ssh "$n" 'ps -eo pid,etime,pcpu,comm --sort=-pcpu | head -4 | tr "\n" " "; sort -n /sys/class/thermal/thermal_zone*/temp 2>/dev/null | tail -1' 2>&1; echo; done
