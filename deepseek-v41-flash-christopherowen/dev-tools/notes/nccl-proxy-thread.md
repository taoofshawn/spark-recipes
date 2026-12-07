# HANDOFF — the NCCL proxy thread: 1 core per node, and it is not what we assumed

**Written 2026-11-30. This is a research-and-decide job, not a ship job. Read §2 first — it
overturns the premise the open-items list recorded, and it changes what "fix" even means.**

---

## 0. The short version

`VLLM::Worker` (NCCL's proxy progress thread) burns **exactly 100 % of one core per node whenever
the lane is busy** — that is ~4 cores cluster-wide under any real load. It is the largest remaining
CPU consumer now that the sparknet proxy is parked.

But it is **not an idle spin**, which is what makes this different from S1:

| load | `VLLM::Worker` (NCCL proxy) | `sparknet-proxy` (S1, parked) |
|---|---:|---:|
| idle, 0 requests | **8.7 %** | 100 % *(accounting artefact — see §2.2)* |
| 3 short streams | 42.1 % | 100 % |
| 8 × 1200-token streams, sustained | **100 %** | 100 % |

So NCCL's proxy already sleeps when there is nothing to do (`proxy.cc:1005` only yields *after*
`ncclProxyGetPostedOps` returns with nothing added, and that function blocks on a condvar —
`proxy.cc:854` — when there is no active transfer at all). Its 100 % is **work**, not waiting. Any plan that assumes "park it in WFE like S1" is
built on a false premise.

---

## 1. Why this is a genuinely different problem from S1

S1 worked because the sparknet proxy polls a **GPU-written** word in a tight loop while doing
nothing else, so a park could replace the poll at zero cost. NCCL's proxy is not that:

- It is a **real progress engine**: `progressOps()` walks active connections and issues
  `ibv_post_send` / polls CQs. The 100 % is time spent in that function.
- When it has genuinely nothing, it **already blocks** on `pool->cond` (`proxy.cc:854`), not spin.
  Note the guard on the line above it: when `state->active != NULL` the function **returns without
  waiting** (`proxy.cc:846-847`) — so there is a middle state, "ops in flight but none just posted",
  where the loop spins through `progressOps` + `yield`. That middle state is the one worth profiling,
  and it is precisely the sustained-decode case.
- The remaining high-CPU state is "constant work", and you cannot park a thread that is working.

Consequence: the lever here is not WFE, it is **reducing or reshaping the work**, or **moving it off
a core we care about**. Four candidate directions in §4, in ascending order of cost.

---

## 2. What was measured, and two traps

### 2.1 The measurement

Per-thread deltas inside the container over 15–20 s windows, `/proc/*/task/*/stat`, container
cgroup cross-check. `VLLM::Worker` tid **188** is the NCCL proxy progress thread
(`ncclProxyProgress`, `proxy.cc:954`, named `NCCL Progress%2d`).

| window | tid 188 `VLLM::Worker` | tid 196 `sparknet-proxy` | container total |
|---|---:|---:|---:|
| idle | 8.7 % | 100 % | ~1.0 core |
| 3 streams, 400 tok | 42.1 % | 100 % | ~1.5 cores |
| 8 streams, 1200 tok | **100.0 %** | 100 % | ~2.1+ cores |
| after load settles | 8.7 % | 100 % | ~1.0 core |

**The load-proportionality is the headline.** At 8 concurrent streams the proxy saturates a core.
That is the case worth optimising, and it is a throughput/overhead question, not a waiting one.

### 2.2 Trap 1 — `sparknet-proxy` shows 100 % forever, and that is expected

After S1 the sparknet proxy is *parked in WFET*, and `/proc` accounting counts a parked thread as
on-CPU. This was established in the S1 work: spin, armed and unarmed all report 100 %. **Do not
read `sparknet-proxy`'s 100 % as a spin** — it is the accounting blindness, and the plug meters are
the instrument for it. This matters here because a naive `top` read makes it look like S1 did
nothing, and it inflates the container total in every table above.

### 2.3 Trap 2 — two threads are named `VLLM::Worker`

`tid 188` (the NCCL proxy, load-proportional) and tids 192–195, 226–228 (idle, ~0 %) all carry that
name. Attribute by **tid**, never by name. `perf -p <pid>` over the whole process mixes them: the
2026-11-27 profile that put 14.6 % in `__schedule` via `ncclProxyProgress` was taken at rest and is
therefore mostly *idle* behaviour, not the busy case.

---

## 3. What exists already — check these before writing any code

The pinned NCCL is **v2.30.7-1** (`73cf1122`), rebuilt for SM121 from source, with four site patches
(`patches/nccl/series`: IB fence, bidirectional rings, balanced channels, adaptive small-ring
threads). The image **compiles it**, so a new patch is a normal, supported change — no Dockerfile
work needed beyond rebuilding.

Two knobs that could solve this without touching C, neither currently set in this recipe:

| knob | source | what it does |
|---|---|---|
| `NCCL_PROXY_CPUSET` | `proxy.cc:931-947`, `ncclStrListToCpuset` | affinity for the proxy thread(s). Read once at `proxyCpusetOnceFunc`. **This is the cheapest possible lever**: the thread is already pinned somewhere inside `5-9,15-19` by the container cpuset, and the question is whether moving it changes anything |
| `NCCL_PROGRESS_APPENDOP_FREQ` | `proxy.cc:926`, default **8** | how many progress iterations between `ncclProxyGetPostedOps` calls. Raising it means fewer lock attempts, more pure progress. Directly targets the busy-loop overhead |

Both are one-line `.environment` additions and a lane restart — **no rebuild**. §4.1 and §4.2.

---

## 4. Candidate directions, cheapest first

### 4.1 Try `NCCL_PROGRESS_APPENDOP_FREQ` first (no rebuild)

The default 8 means: every 8 progress iterations, take `pool->mutex` and check for new ops. Under
sustained decode that is a lot of lock traffic on the hot path. Raising it (16, 32, 64) is a
one-variable experiment that could cut the thread's CPU without any code change.

**Accept only if** steps/s and `ttft_p99` hold (this knob affects *latency to notice new work*, so
`ttft` is the risk) **and** the tid-188 share drops. Measure at sustained 8-stream load, not idle —
at idle the thread is already at 8.7 % and there is nothing to win.

### 4.2 Try `NCCL_PROXY_CPUSET` (no rebuild)

Move the proxy thread to an E-core (`0-4,10-14`) or to the core the scheduler would pick anyway.
Rationale: it is 100 % of *a* core, but it is not latency-critical the way engine threads are — it
is a support thread feeding the NIC. Putting it on an A725 keeps the P-cores for the engine.

**Risk, and it is real:** every one of the proxy's wakeups now lands on a slower core, so a latency
regression is plausible. jetspark's E-core measurements went both ways (`−30 %` when the whole
process moved, "no cost" for a narrow thread). **Measure `ttft_p99` and steps/s, not just CPU.**
This is the experiment most likely to produce a cheap win *and* the one most likely to be a trap.

Note the container cpuset is `5-9,15-19` (8 P-cores, `nproc`=8 inside), so cores `0-4,10-14` are
**not visible** to the container at all — an E-core placement needs the container cpuset widened in
`config/cluster.json` `docker_run_args`, which is a bigger change than it sounds and affects every
thread. Check that before assuming §4.2 is a one-liner.

### 4.3 Reduce the work: profile the busy case properly (no rebuild)

Nobody has profiled tid 188 **under sustained load**. Before designing a patch, get:

```
# while 8 streams are running, attr by tid
perf record -g -p $(docker inspect -f '{{.State.Pid}}' spark-ds41f) -- sleep 20
perf report --tid 188
```

If the time is in `ibv_post_send` / `ibv_poll_cq` (the NIC), no C change helps — the answer is
fewer/fatter operations or a different channel count. If it is in the mutex or the queue walk, a
patch is plausible. **This measurement decides §4.4 and it costs 20 minutes.**

### 4.4 Code change — only if §4.3 says the time is in NCCL's own bookkeeping

Realistic shapes, in order of preference:

1. **Batch more per wakeup** — raise `ProxyAppendBatchSize` (`proxy.cc:833`, default 16) or the
   append frequency together, so one pass issues more ops. Config-only, try before patching.
2. **Avoid the redundant mutex** — `ncclProxyGetPostedOps` takes `pool->mutex` every 8 iterations
   even when it then finds nothing. A lock-free peek at `pool->nextOps` before locking would cut
   contention. Small, contained, and testable in isolation.
3. **A cheaper wait** — *not* WFE. The thread already blocks on a condvar; there is nothing to park.

**Do not** attempt a WFE patch here. Applying S1's mechanism to a thread that is genuinely working
would either do nothing (it is not waiting) or add a wake latency to the critical path.

---

## 5. Constraints and traps specific to this work

| constraint | why it matters |
|---|---|
| **The image compiles NCCL from source** (`docker/Dockerfile:162-174`, `make src.build NVCC_GENCODE=…sm_121`) | a patch is supportable, but every trial costs a rebuild (~61 s warm / 1026 s cold) plus distribute (up to 1540 s) plus a boot |
| **Four site patches already exist** in `patches/nccl/series` | a fifth must be appended and the lock re-derived by `bin/spark build prepare --lock` — **never hand-write `patch_head`/`expected_tree`**, `git am` folds in the pinned `PATCH_COMMITTER` (this bit us on S1) |
| **NCCL-init hang is the failure mode** | a bad patch does not degrade, it hangs the cluster at `ncclCommInitRank`. Always keep the previous image on the workers until the new one boots |
| **`NCCL_THREAD_THRESHOLDS=-2 -2 -2 1 1 1` is already set** | this lane already tunes NCCL's thread thresholds. Understand what it is doing to the proxy before adding another knob, or you will be tuning against yourself |
| **`/proc` accounting is blind to parked threads** | do not use `top` for S1-vs-this comparisons; use the plug meters (`kasa_power_watts`) for power and tid-level deltas for CPU |
| **Container cpuset is `5-9,15-19`** | E-cores are invisible inside the container; a placement experiment needs a `docker_run_args` change |
| **This is 4 cores cluster-wide under load, not at idle** | the win only shows under traffic. Do not bench at idle and conclude there is nothing there |

---

## 6. Measurement plan (do this before any code)

1. **Establish the baseline properly.** Sustained 8-stream decode, tid 188's share, steps/s,
   `ttft_p50/p99`, plug watts. The idle number (8.7 %) is not the baseline that matters.
2. **`NCCL_PROGRESS_APPENDOP_FREQ` sweep** — 8 (current) / 16 / 32 / 64. One variable, no rebuild.
3. **`NCCL_PROXY_CPUSET`** — only if the cpuset question in §4.2 is resolved first.
4. **`perf` tid 188 under load** — decides whether a patch is even possible.
5. Only then design a patch, and only if step 4 says NCCL's own code is the cost.

Each arm: same boot, warm engine ≥ 30 min, `--min-samples ≥ 6`, per-round analysis (the S1 work
learned these the hard way — see `research.md` 2026-11-29 and the 2026-11-28 correction).

---

## 7. Files and where things are

| path | what |
|---|---|
| `patches/nccl/series` + `0001..0004-*.patch` | the four existing NCCL site patches; a fifth goes here |
| `docker/Dockerfile:159-174` | the `nccl-builder` stage — how the lib is built and installed |
| `docker/Dockerfile:251-255` | the five `local.spark-ds41f.nccl.*` labels |
| `upstreams.lock.json` `.sources.nccl` | pin `v2.30.7-1` / `73cf1122`, `patch_series`, tree |
| `upstream/config/cluster.json` `.environment` | where `NCCL_PROGRESS_APPENDOP_FREQ` / `NCCL_PROXY_CPUSET` would go |
| `upstream/VENDORED-AT.md` | site-patch conventions; S1's entry is the template for a series patch |
| `research.md` "Open items" | the durable list; update it when this lands |

**NCCL source on the head node:** `/tmp/ncclsrc/src` (checked out from the pinned tag; `/tmp` is not
durable — re-clone with `git clone --filter=blob:none --no-checkout --branch v2.30.7-1` and
`git checkout 73cf1122 -- src/`).

Key source locations, for when you are reading it:

- `proxy.cc:954` — `ncclProxyProgress`, the thread
- `proxy.cc:854` — the condvar wait when genuinely idle (**it already sleeps**)
- `proxy.cc:1005` — `yield()` after "no request progressed" (the busy-ish case)
- `proxy.cc:926` — `NCCL_PROGRESS_APPENDOP_FREQ`
- `proxy.cc:931` — `NCCL_PROXY_CPUSET`
- `proxy.cc:833` — `NCCL_PROXY_APPEND_BATCH_SIZE` (used at `:878`)
- `enqueue.cc:1228` — a different spin (work-FIFO availability); not this thread's problem

---

## 8. What would count as success

| outcome | verdict |
|---|---|
| a config knob cuts tid 188's share at 8 streams with no `ttft_p99` change | **ship it** — cheapest possible result, no rebuild |
| perf shows the time is in `ibv_*` calls | **stop** — no code change helps; record it and close the item |
| a patch cuts the share but adds wake latency | reject, as with S1's first A/B — a cooler engine that stalls the tail is a regression |
| nothing moves the number | record it; the honest conclusion is that 1 core/node is the price of this transport on this hardware |

---

## 9. Ground rules

- Do not open PRs; push a topic branch and report the branch + range.
- Do not edit tracked files on the nodes over SSH.
- Do not rebuild the image for a config experiment — `cluster.json` `.environment` + a lane restart
  is enough for §4.1/§4.2, and the restart is ~156 s warm.
- Never hand-write `patch_head` / `expected_tree`; re-derive with
  `bin/spark build prepare --lock --only nccl`.
- One variable at a time, and prove engagement the way S1 did (`roce_stat(7)` was the anti-silent-
  inert check there; here the equivalent is reading the actual env inside the container plus a
  tid-level number that moved).
- If you stop mid-experiment, restore the environment block and report the state — the S1 work left
  a trail of exactly this, and the restore is what made it reviewable.

---

## 10. Correcting the record

The open-items list in `research.md` describes this as "*`VLLM::Worker` at ~99 % of a core,
`ncclProxyProgress` → `this_thread::yield()`*" — which reads as an idle spin. **That is wrong**, and
this handoff supersedes it: at idle the thread is at 8.7 %; the 100 % is under load, and the
`yield()` is the no-work-progressed branch of a loop that is otherwise doing real NIC work. When this
work concludes, fix that line.
