# HANDOFF — B3 re-run with the corrected probe, the c8 repeat, and `transfer_host`

> **STATUS 2026-12-10 21:00 ET: this window ran.** Results in `REPORT-ds41f-1209-b3-rerun-20261210.md`
> and the analysis in `research.md` (2026-12-10, night). Short version: the corrected probe clears the
> transport gate and compiles the one-shot kernels on every rank, then **all four ranks die inside the
> first eager check** (`CUDA error: unspecified launch failure`) with **no Xid/NVRM on any node** — so
> B3 is *unproven*, not proven-broken, and the serving engine demonstrably uses the one-shot path. The
> `sed` block below is corrected (the first run's version produced a broken mount); the c8 rows in
> that report are not comparable across clients (methods A/B), and `transfer_host` was measured and
> wired (`48b43a8`). A future re-run needs new information about the crash, not another blind pass.

**Next diagnostic for the crash (cheap, one window, needs the owner's go).** The run that matters
crashed in the **first eager** `verify(collect())` (not in a graph), after the one-shot kernels
compiled, with no Xid on any node. The probe has a `--lengths` flag (default
`5120 30720 245760 1048576`) that sets the message sizes for its checks: run it once with
`--lengths 64` appended to the *rendered* command (the only change), still with the corrected probe
copy. If small messages pass, the failure is shape-dependent and points at a one-shot kernel's size
assumption — that is upstream's to fix, but it identifies the culprit. If it fails at 64 bytes too,
the one-shot path in a standalone process is broken at this pin regardless of size, and the serving
engine's use of it needs a second look (it demonstrably compiles the kernels and serves, so the two
would then disagree and that disagreement is the finding).

**Owner's scope for this window:** the last open validation gate plus two follow-ups.

| phase | what | lane down? | time |
|---|---|---|---|
| 0 | preconditions, corrected probe on each node, the **pre-window c8 sample** | no | ~10 min |
| 1 | **B3 re-run** with the probe's attribute-name fix | **yes, ~10 min** | 10–15 min |
| 2 | **c8 repeat** on the post-B3 boot, after ≥30 min warm | no | ~2 min of requests |
| 3 | **`transfer_host`**: measure the CX7 copy path, then (only if justified) wire it into the node map | no | ~20 min |

Phase 1 is the last unrun gate; if it passes, the 1209 validation is complete and only the promotion
(owner) remains. Phase 2 turns the KV A/B's one-boot result into a boot-to-boot check; phase 3
addresses the 5,975 s image-copy leg. Everything else is already recorded in `research.md` and the
two earlier reports.

## State when this handoff was written (2026-12-10 19:00 ET)

| | |
|---|---|
| lane | **serving** `spark-ds41f:1209`, all four nodes, up 9 h, `/v1/models` 200 |
| KV line | `12,032,860 tokens, 11.48x` (`copy_drafts_max_drafts: 30` in the tree) |
| nodes' checkout | `dev` @ `31dc04e`, clean, all four |
| workstation | `dev` @ `f795baa`, clean; tooling under `dev-tools/` |
| hold | none — take one before phase 1 |

## 0. Rules, and what is allowed

Allowed: `./bin/stop.sh` / `./bin/start.sh` (phase 1 stops the lane — that is the point of the
window); `python3 bin/spark topology probe <node>` to render a rank; the **rendered**
`docker run --rm --name=spark-collective-probe …` with the one documented mount substitution;
`docker ps` / `docker logs` / `docker rm -f spark-collective-probe`; `scp` of a **temporary** test
file to `/tmp` on the workers (phase 3, deleted afterwards); HTTP to `:8000`; `bin/spark build
distribute` **plans only**; commits on `dev` from the workstation.

Not allowed: any other `docker run/rm`; touching the `spark-ds41f` container by hand;
`--change-shape`; editing tracked files on a node; `prompt_logprobs` or `echo`+`logprobs` (#1356);
pushing `main`; promoting; forcing an image copy or a `cluster sync --apply`.

## 1. Phase 0 — prepare, and the pre-window c8 sample

On the head:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
docker logs spark-ds41f 2>&1 | grep "GPU KV cache size" | tail -1     # 12,032,860 / 11.48x
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8000/v1/models
git -C ~/code/spark-recipes log -1 --format='%h %s'
```

Write the hold file (`~/spark-hold.json`: holder, since, expected_end ≈ 75 min, heartbeat, rule
"B3 corrected re-run + c8 repeat + transfer_host; lane down only for phase 1").

**Corrected probe — run the block below on each node** (head and each worker; it uses `hostname`
to pick its rank). Scratch only: the repo file is never edited.

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
NODE=$(hostname)
sed 's/getattr(communicator, "sparknet_ar_comm", None)/getattr(communicator, "sparknet_ar_comm", None) or getattr(communicator, "roce_ar_comm", None)/' \
  scripts/probe_collectives.py > /tmp/b3-probe-corrected.py
diff scripts/probe_collectives.py /tmp/b3-probe-corrected.py          # must show exactly one line: the adapter = ...
python3 bin/spark topology probe "$NODE" 2>/dev/null | tail -1 > /tmp/b3-probe.sh
# replace the WHOLE --volume token: the render prints an absolute path, so a substring match on
# `scripts/probe_collectives.py:/probe.py:ro` would leave `…/upstream//tmp/…` (Docker then creates
# an empty directory and python3 reports "can't find '__main__' module").
sed -i -E 's#--volume [^ ]*probe_collectives\.py:/probe\.py:ro#--volume /tmp/b3-probe-corrected.py:/probe.py:ro#' /tmp/b3-probe.sh
grep -o -- '--volume [^ ]*' /tmp/b3-probe.sh                          # must be exactly /tmp/b3-probe-corrected.py:/probe.py:ro
echo "$NODE: overrides=$(grep -c b3-probe-corrected /tmp/b3-probe.sh) $(grep -o -- '--rank [0-9]' /tmp/b3-probe.sh)"
```

Each node must print `overrides=1` and the right rank (0 on the head, 1–3 on the workers). If
`topology probe` errors on a node, stop — a precondition failure is not something to work around.

**Pre-window c8 sample** (the current boot is 9 h warm — the reference point). Same shape as the
2026-12-10 Phase A/B samples so the numbers compare: a fixed prompt, `temperature 0`,
`max_tokens 128`, one request, then eight concurrent. Run it on the head:

```bash
python3 - <<'PY'
import concurrent.futures as cf, json, time, requests
BASE, MODEL = "http://10.69.43.170:8000/v1", "deepseek-v41-flash"
PROMPT = ("Reply with exactly 128 tokens of plain prose describing how a ring of four machines "
          "passes messages hop by hop. No lists, no code, no headings.")
def one():
    t0 = time.perf_counter()
    r = requests.post(BASE + "/chat/completions", json={"model": MODEL,
        "messages": [{"role": "user", "content": PROMPT}], "temperature": 0, "max_tokens": 128},
        timeout=(15, 600))
    total = time.perf_counter() - t0
    ct = (r.json().get("usage") or {}).get("completion_tokens")
    return {"completion_tokens": ct, "total": round(total, 3),
            "decode_tok_s": round(ct / total, 2) if ct and total else None}
def run(n):
    with cf.ThreadPoolExecutor(max_workers=n) as ex:
        return [f.result() for f in [ex.submit(one) for _ in range(n)]]
print(json.dumps({"c1": run(1), "c8": run(8)}, indent=1))
PY
```

Record both rows verbatim. This non-streaming client reports `decode_tok_s = completion_tokens ÷
total`, while the Phase A client subtracted TTFT — that is fine as long as **the same method is used
before and after**; do not mix the two.

## 2. Phase 1 — B3 re-run (lane down)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh
docker ps -a --format '{{.Names}}' | grep spark-ds41f || echo "lane down, good"
```

Rank 0 first, then the three workers in parallel (the probe's process-group init has a 90 s window):

```bash
( bash /tmp/b3-probe.sh > /tmp/b3-rank-spark-0f0b.log 2>&1; echo $? > /tmp/b3-rank-spark-0f0b.exit ) &
sleep 5
for n in spark-6d14 spark-6d90 spark-6d24; do
  ( ssh -o BatchMode=yes "$n" "bash /tmp/b3-probe.sh > /tmp/b3-rank-$n.log 2>&1; echo \$? > /tmp/b3-rank-$n.exit" ) &
done
wait
```

**Judge.** A passing rank prints one final JSON line and exits 0; a failing rank prints a traceback
and no JSON. Read each node's own files:

```bash
echo "spark-0f0b exit=$(cat /tmp/b3-rank-spark-0f0b.exit)"; tail -1 /tmp/b3-rank-spark-0f0b.log | head -c 300; echo
for n in spark-6d14 spark-6d90 spark-6d24; do
  echo -n "$n exit="; ssh -o BatchMode=yes "$n" "cat /tmp/b3-rank-$n.exit"
  ssh -o BatchMode=yes "$n" "tail -1 /tmp/b3-rank-$n.log | head -c 300"; echo
done
```

**Pass** = exit 0 on all four **and** every final line is the JSON summary with `"passed": true`,
`"transport": "oneshot-ring4"`, a non-empty `"checks"` list (eager and graph replay, bf16 and fp32)
and a `"proxy"` block whose `ops_posted` moved. **Fail** = any non-zero exit; record that rank's last
40 lines — the traceback names the failing check (`oneshot … unavailable`, `image did not apply …`,
`proxy never posted payload on …`, or a bit-exact mismatch).

Teardown and bring the lane back — if it failed, do the restart **first**, then report:

```bash
for n in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh -o BatchMode=yes "$n" "docker ps -a --format '{{.Names}}' | grep spark-collective-probe || echo $n clean"
done
./bin/start.sh
docker logs spark-ds41f 2>&1 | grep "GPU KV cache size" | tail -1     # expect 12,032,860 / 11.48x
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8000/v1/models
```

Keep for the report: the four exit codes, each rank's final line (or traceback), and the
`NCCL INFO NET/IB` / channel lines from each log.

## 3. Phase 2 — the c8 repeat (no downtime)

The 1209 KV A/B has **one boot per arm**. The `30` arm measured c8 per-request **63.02–63.09 tok/s**
(n=8) against the `31` arm's **50.51–51.82** (n=8): non-overlapping, but one boot each. This phase
adds boot-level samples of the `30` arm — the pre-window sample (§1) and one on the post-B3 boot.

Wait at least **30 minutes after the restart** (phase 3 fills the time), then re-run the §1 sampler on
the head and tabulate:

| sample | boot | c8 per-request (median, range) | c1 |
|---|---|---|---|
| 2026-12-10 Phase A/B, `31` | boot #1 | 51.49 (50.51–51.82) | 92.96 |
| 2026-12-10 Phase B, `30` | boot #2 | 63.05 (63.02–63.09) | 92.96 |
| pre-window, `30` | current boot (9 h) | from §1 | from §1 |
| post-B3, `30` | post-B3 boot | from this phase | from this phase |

Expect the two new `30` samples within a few percent of 63 tok/s. A materially lower number on a fresh
boot would say the first sample was warm-up-assisted — the direction would stand, the magnitude would
need revising. Record either way; do not tune anything.

## 4. Phase 3 — `transfer_host` for the CX7 copy path (no downtime)

The last sync took 767 / **5,975** / 691 s per worker over the Wi-Fi management link. The head has a
direct CX7 link to rank 1 (`10.10.1.2`) and rank 3 (`10.10.4.4`; both SSH-verified 2026-12-10); rank 2
is **not** directly cabled and keeps the LAN. `transfer_host` affects **bulk copies only** — the
`docker save | ssh … docker load` image pipeline and lab bundles; control SSH keeps using the node
`name`, so it cannot change a start, a sync's checks or doctor.

1. **Measure first.** On the head:

   ```bash
   head -c 1G /dev/urandom > /tmp/copytest.bin
   for pair in "spark-6d14 10.10.1.2" "spark-6d24 10.10.4.4"; do
     set -- $pair
     for target in "$1" "$2"; do
       /usr/bin/time -f "via $target: %e s" scp -q -o BatchMode=yes /tmp/copytest.bin "$target:/tmp/copytest.bin"
       ssh -o BatchMode=yes "$target" 'rm -f /tmp/copytest.bin'
     done
   done
   rm -f /tmp/copytest.bin
   ```

   Record both rows (LAN vs CX7). **If the CX7 leg is not clearly faster, stop here and report** —
   do not wire the map.
2. **Wire it** (workstation, `dev`, only if justified): the map is generated, so add `transfer_host`
   in `dev-tools/vendor/appliers/nodes-map.py` for ranks 1 and 3 (`"10.10.1.2"`, `"10.10.4.4"`),
   regenerate `upstream/config/nodes-ring4.json`, and commit both together (the reproduction
   invariant: the applier must produce the committed map).
3. **Pull on all four nodes**, then verify without copying anything:

   ```bash
   git -C ~/code/spark-recipes pull --ff-only
   cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
   python3 bin/spark doctor                                     # configuration OK
   python3 bin/spark render spark-0f0b > /tmp/render-after.txt  # byte-identical to before
   python3 bin/spark --cluster-config config/cluster.json build distribute    # PLAN ONLY
   ```

   The distribute plan prints one `docker save … | ssh <user>@<host> docker load` line per worker:
   ranks 1 and 3 must show the CX7 addresses, rank 2 its name. That is the proof the setting is live;
   nothing is copied until a later `--apply` (the post-promotion sync).

## 5. Hand back

Lane **serving** on `dev` with the hold removed, plus a report at
`dev-tools/handoffs/REPORT-ds41f-1209-b3-rerun-20261210.md` on `dev`, with:

1. phase 0 state and the one-line probe diff;
2. phase 1: four exit codes, each rank's final line or traceback, the NCCL HCA/channel lines, and a
   one-sentence **B3 pass/fail**;
3. the restart: ready time, KV line, health;
4. phase 2's table with both new c8 samples;
5. phase 3's throughput numbers, whether the map changed, and the distribute-plan proof;
6. anything that did not match this handoff, with the log lines.

**Do not start the promotion** — no flip-back commit, no `promote-to-prod.sh`, nothing to `main`.
That is the owner's next step, after this report.
