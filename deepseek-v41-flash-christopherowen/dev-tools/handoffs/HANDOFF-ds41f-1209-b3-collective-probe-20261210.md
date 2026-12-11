# HANDOFF — B3: the model-free collective probe (`spark-ds41f-1209`, `tp4-ring-4k`)

> **STATUS 2026-12-10: this run was executed and B3 did not pass — for a reason that is in the
> tag, not in the lane.** All four ranks exited 1 at `probe.py:155` ("oneshot collectives requested
> but unavailable; refusing a fallback-only pass") before any collective check. The tag contradicts
> itself: `scripts/probe_collectives.py:151` reads `communicator.sparknet_ar_comm`, while
> `candidate-81/vllm/0002-…patch` assigns `self.roce_ar_comm`, and no other code defines the former.
> sparknet v0.6.0's adapter has every attribute the probe uses (including `self.disabled`), so a
> probe with the corrected name exercises the real transport — the one-line fix, `sed` and `diff`
> were validated on 2026-12-10. The run itself is in `REPORT-ds41f-1209-b3-probe-20261210.md` and
> the analysis in `research.md` (2026-12-10, later). **The corrected re-run, the c8 repeat and the
> `transfer_host` measurement now live in `HANDOFF-ds41f-1209-b3-rerun-transfer-20261210.md`** —
> use that one; the window/start-order/teardown/restart content below still applies.

**This is the only gate the 1209 validation left unrun.** Everything else is recorded in
`REPORT-ds41f-1209-gates-and-ab-20261210.md` and reviewed in `research.md` (2026-12-10). B3 needs
the lane **down** and all four probe ranks up at once, and the 1209 gate set had no sanctioned way
to run it: `bin/spark topology probe` renders the `docker run` but takes no `--apply`. This handoff
grants that one allowance and nothing else.

**What B3 proves that nothing else does:** the actual vLLM TP communicator over the ring —
all-reduce, all-gather and reduce-scatter, eager and inside CUDA graphs, bit-exact, on every rank;
the sparknet one-shot proxy posting real payload on every HCA; and the transport identity
(`oneshot-ring4`) matching the image. The old G5/G9 greps (`Connected all rings`, `RouteFinal`)
belonged to a host NCCL patch this lane does not use and could never pass; the day-to-day evidence
since then is the gid gate PASS, preflight `ALL CHECKS PASS` and 0 `NCCL WARN` — necessary, not
sufficient.

## State when this handoff was written (2026-12-10 09:20 ET)

| | |
|---|---|
| lane | **serving** `spark-ds41f:1209` (container `spark-ds41f`, up 8 h), all four nodes |
| nodes' checkout | `dev` @ `31dc04e` (or later; the probe script is unchanged since), clean |
| image | `spark-ds41f:1209`, six labels ✓ (built and verified 2026-12-09) |
| KV line | `12,032,860 tokens, 11.48x` (the `copy_drafts_max_drafts: 30` boot) |
| memory | head `MemAvailable` ≈ 21 GiB while serving; ≈ 117 GiB with the lane down |
| hold | none — take one before you stop anything |

## 0. Allowed, and not allowed

**Allowed for this run:**

- `./bin/stop.sh` and `./bin/start.sh` in `deepseek-v41-flash-christopherowen` (the lane goes down
  for the probe and comes back up afterwards — that is the point of this window);
- on each node: `python3 bin/spark topology probe <node>` **to render** its rank command;
- the **rendered** `docker run --rm --name=spark-collective-probe …` on each node, exactly as
  rendered (it is a read-only mount of `scripts/probe_collectives.py`, `--gpus=all`, 12 GiB);
- `docker ps`/`docker logs`/`docker rm -f spark-collective-probe` for that one container name;
- HTTP checks against `:8000` after the lane is back.

**Not allowed:** any `docker run/rm` other than `spark-collective-probe`; touching the
`spark-ds41f` container by hand; `--change-shape`; editing files on a node; pushing `main`;
promoting; running the probe while the lane is up (the engine holds the GPUs); any `prompt_logprobs`
or `echo`+`logprobs` request (#1356).

## 1. Preconditions (5 min)

```bash
# on the head
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
git -C ~/code/spark-recipes status --porcelain --branch   # dev, clean
docker ps --format '{{.Names}}\t{{.Image}}' --filter name=spark-ds41f   # the lane is serving
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8000/v1/models  # 200
free -g | sed -n 2p                                       # record; the lane is still up
```

Take the window: write `~/spark-hold.json` on the head with your holder name, `since`,
`heartbeat`, `expected_end` and the rule "B3 collective probe: lane down for ~10 min, all four
probe ranks". Remove it when you hand back.

On **each** node (head and workers), render the rank command now, while the tree is known good:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
python3 bin/spark topology probe <node-name> | tail -1 > /tmp/b3-probe-<node>.sh
head -c 120 /tmp/b3-probe-<node>.sh      # expect: docker run --rm --name=spark-collective-probe …
grep -o -- '--rank [0-9] --world-size 4 --master-addr 10.69.43.170 --master-port 29999' /tmp/b3-probe-<node>.sh
```

`topology probe` prints a `# Plan only…` comment line first; `tail -1` keeps the command. Edge:
this was verified on the head and on `spark-6d14` on 2026-12-10 — each node renders its own rank
correctly. The four commands differ only in `--rank` (0 on the head, 1/2/3 on the workers). The
renderer runs the local doctor checks, so a failure here is a real precondition failure — stop and
report.

## 2. Stop the lane (1 min)

On the head:

```bash
./bin/stop.sh              # captures each node's engine log into logs/, then removes the containers
docker ps -a --format '{{.Names}}' | grep spark-ds41f || echo "lane down, good"
free -g | sed -n 2p        # expect ≈117 GiB available
```

Do not remove or restart anything else. `model-name-proxy` stays.

## 3. Run the probe (all four ranks, 2–6 min)

**Rank 0 first, then the workers within ~5 s.** The probe's process-group init has a 90 s timeout,
so the master (rank 0, the head) must be listening when the workers connect.

On the head:

```bash
( bash /tmp/b3-probe-spark-0f0b.sh > /tmp/b3-rank0.log 2>&1; echo $? > /tmp/b3-rank0.exit ) &
sleep 5
```

Then, from the head, launch the three workers in parallel (this is the only parallelism that
matters — do not start them one at a time):

```bash
for n in spark-6d14 spark-6d90 spark-6d24; do
  ( ssh -o BatchMode=yes "$n" "bash /tmp/b3-probe-$n.sh > /tmp/b3-rank-$n.log 2>&1; echo \$? > /tmp/b3-rank-$n.exit" ) &
done
wait                       # the head's probe too (it is the rank-0 background job)
cat /tmp/b3-rank0.exit /tmp/b3-rank-*.exit 2>/dev/null | sort | uniq -c
```

Every rank must exit **0**. A rank that hit the 600 s ceiling exits **124**; a collective or
transport failure exits non-zero and prints a traceback. **The exit files are written on each node**
(`/tmp/b3-rank0.exit` on the head, `/tmp/b3-rank-<node>.exit` on the workers) — a glob run on the
head sees only rank 0, so read them per node.

### Re-run, corrected (the sanctioned deviation from "rendered exactly")

The 2026-12-10 run failed because the tag's probe reads an attribute the tag's vLLM patch never
sets (`sparknet_ar_comm` vs `roce_ar_comm`, see the STATUS block). To get B3's real evidence, change
**only the probe's introspection**, never the transport:

1. On each node, make the corrected copy (do not edit the repo file):

   ```bash
   sed 's/getattr(communicator, "sparknet_ar_comm", None)/getattr(communicator, "sparknet_ar_comm", None) or getattr(communicator, "roce_ar_comm", None)/' \
     ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream/scripts/probe_collectives.py > /tmp/b3-probe-corrected.py
   diff ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream/scripts/probe_collectives.py /tmp/b3-probe-corrected.py | head   # exactly one line
   ```

2. In that node's rendered `/tmp/b3-probe-<node>.sh`, replace only the mount source
   `<checkout>/scripts/probe_collectives.py:/probe.py:ro` with `/tmp/b3-probe-corrected.py:/probe.py:ro`.
   Nothing else changes — same image, same env, same ranks, same port.

3. Run it exactly as §3 says. That is the only deviation this handoff allows, and the report must
   say so and quote the one-line diff.

### Judge, corrected

A passing rank prints one final JSON line and exits 0; a failing rank prints a traceback and no JSON.
Read each rank's own files (the head's are `rank0`; the workers' carry their node name):

```bash
# head
echo "spark-0f0b exit=$(cat /tmp/b3-rank0.exit)"; tail -1 /tmp/b3-rank0.log | head -c 200; echo
# each worker
for n in spark-6d14 spark-6d90 spark-6d24; do
  echo -n "$n exit="
  ssh -o BatchMode=yes "$n" 'cat /tmp/b3-rank-'"$n"'.exit; tail -1 /tmp/b3-rank-'"$n"'.log | head -c 200'
  echo
done
```

## 4. Judge the result

On each node, the run's last stdout line is one JSON object:

```bash
for n in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  case $n in spark-0f0b) f=/tmp/b3-rank0.log;; *) f=/tmp/b3-rank-$n.log;; esac
  ssh -o BatchMode=yes "$n" "tail -1 $f" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["rank"], d["transport"], "passed=", d["passed"], "checks=", len(d["checks"]))'
done
```

**Pass looks like, on all four ranks:** exit 0, and a final line with
`"passed": true`, `"transport": "oneshot-ring4"`, `"checks"` containing the eager and
graph-replay cases for both `torch.bfloat16` and `torch.float32`, and a `"proxy"` block whose
`ops_posted` is greater than at start (the script raises by itself if the one-shot proxy carried no
payload; a `nccl-ring` transport or a disabled adapter is a hard failure, not a fallback pass).

Also keep, for the record:

- the `NCCL_DEBUG=INFO` lines from each rank log (grep `NET/IB|Connected|ring`), which name the
  HCAs and channels the communicator actually used;
- the RDMA error counters if you want them (they need `--counter-samples`, which the rendered
  command does not pass — do **not** edit the rendered command; the correctness run is the gate).

## 5. Teardown and restart (3 min)

```bash
# on every node: the probe uses --rm; verify nothing is left
ssh -o BatchMode=yes <node> "docker ps -a --format '{{.Names}}' | grep spark-collective-probe || echo clean"
# if a container did linger (hard kill): docker rm -f spark-collective-probe
```

Then bring the lane back, on the head:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/start.sh             # warm boot, expect ready in ~85 s
docker logs spark-ds41f 2>&1 | grep "GPU KV cache size" | tail -1
# expect: 12,032,860 tokens … 11.48x
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8000/v1/models   # 200
```

Remove the hold file when the lane is serving again.

## 6. If the probe fails

The lane is **down** at that moment — restart it first, then report:

```bash
./bin/start.sh             # recovery; the probe container is --rm and already gone
```

Record: which rank failed, its exit code, its last 40 lines (the traceback names the failing
check — transport identity, proxy health, or a bit-exact collective mismatch), whether the other
ranks exited 0 or hung, and the NCCL lines around the failure. **Do not** re-run the probe more than
once without new information, do not edit the probe script on a node, and do not treat a partial
pass as a pass.

## 7. Report

Write `dev-tools/handoffs/REPORT-ds41f-1209-b3-probe-<date>.md` (on the workstation, `dev` — not on
a node) with:

1. the state before the window (image, commit, KV line) and the hold taken/removed;
2. the four exit codes and, verbatim, each rank's final JSON line (or a pointer to the log path);
3. the transport, the number of checks per rank, and the NCCL HCA lines;
4. the post-probe restart: ready time, KV line, health;
5. anything that did not match this handoff, with the log lines;
6. whether B3 is a **pass** or a **fail**, in one sentence.

Then the B3 row in `research.md`'s open items can be closed (pass) or re-scoped (fail), and the
lane is handed back serving on `dev`.
