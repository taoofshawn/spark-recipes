# REPORT — `spark-ds41f-1209` Phase A + Phase B run, 2026-12-10

Full record of the run of `HANDOFF-ds41f-1209-gates-and-promotion-20261210.md` §1–§3 on head
`spark-0f0b` + workers `spark-6d14` / `-6d90` / `-6d24`. Phase C was **not** run (see §7).

Times below are UTC as the engine logs print them; ET equivalents in brackets where useful.
Raw gate output is kept on this workstation at `.research/phaseA_results.jsonl` (dev-only scratch,
not tracked).

**Stopped at:** nothing was stopped short of a gate. Phase A and Phase B are recorded. One gate —
B3 — could not be executed under this run's rules, and it is reported as such rather than worked
around (§6).

---

## 1. Attempt log, in order

| step | what happened |
|---|---|
| read | handoff + recipe `README.md` (divergence / 1209 issue / failure tables) + `research.md` 2026-12-10 entry before touching anything |
| state | workstation `dev` @ `60e4c75`, clean; all four nodes `dev` @ `34475f2`, `git status --porcelain` **empty on all four** (the retired-lane debris the previous report listed is gone); lane serving `spark-ds41f:1209`, health 200, model id + `max_model_len` correct |
| hold | took `~/spark-hold.json` on the head as `agent-lead-ds41f-1209-gates-20261210`; removed at the end of the run |
| Phase A | A1–A11 against the boot that was already serving (boot **#1**); no restart needed, none taken during A; A10 did not kill the engine |
| B1 | applier knob + shape block, static verify, commit `31dc04e`, push, pull on all four nodes, `stop.sh` → `start.sh` (boot **#2**), post-warm decode sample, decision: **keep 30** |
| B2 | `stop.sh` → `start.sh` again (boot **#3**): +83.2 s warm, KV line identical, no leftover container |
| B3 | gid gate PASS from the head; the probe plan renders for all four ranks but **has no `--apply` at this pin** — executing it needs a `docker run`, which this run forbids → recorded, not executed (§6) |
| hand-back | lane brought back up (boot **#4**) so the `dev` lane is handed back serving |

---

## 2. Every boot in this run

| # | boot | type | `GPU KV cache size` line | ready time |
|---|---|---|---|---|
| 1 | 2026-12-09 23:38 ET restart — the boot Phase A ran on | warm | **10,394,503 tokens / 9.91×** | **+83.9 s** (measured in the previous run; KV line re-read here from the live log) |
| 2 | B1 A/B boot, `copy_drafts_max_drafts: 30` @ `31dc04e` | warm + JIT recompile of the affected kernels | **12,032,860 tokens / 11.48×** | **+317.1 s** |
| 3 | B2 idempotence boot | warm | **12,032,860 / 11.48×** (identical) | **+83.2 s** |
| 4 | hand-back boot (after the B3 attempt) | warm | **12,032,860 / 11.48×** | **+81.7 s** |

Cold-boot reference from the previous run: **+1559.7 s** (not re-run here). Every boot above printed
its own `Initial free memory` line: head 112.94–112.95 GiB, workers 114.25–114.29 GiB, all with the
10.5 GiB `kv_cache_memory_bytes` reservation — no unexpected KV line anywhere in this run.

**Phase A's eventual boot state:** Phase A finished on boot #1 (warm, ~62 min old at A11). A10 did
not kill it, so the whole of Phase A ran on one warm boot and that is the state recorded here.

---

## 3. Phase A gate numbers

| gate | number | verdict |
|---|---|---|
| **A1** identity | `GET /v1/models` **200** in **0.73 ms** from the workstation; `id: deepseek-v41-flash`; `max_model_len 1048576`; root snapshot `1bae0e10…` | pass |
| **A2** prose chat | coherent, factual (George Eliot / *Middlemarch* / 1871–72, correctly notes the plot centres on a fictional Midlands town rather than a city); **0 × `U+FFFD`**; TTFT **0.216 s**, total 4.892 s, 478 completion tokens (407 reasoning) | pass |
| **A3** forced tool call | well-formed `tool_calls`: `lookup_population`, arguments `{"city": "Lisbon"}` — **valid JSON**; 10 streamed chunks, `finish_reason: tool_calls`; TTFT 0.348 s (streamed) / 0.621 s total (non-streamed) | pass |
| **A4** emoji/CJK decode | **0 × `U+FFFD`** on both runs (320-token run and 700-token run); the exact strings `\U0001F6E7 hello 中柱 あ ☃ \U0001F9DD`, `def f(x): return x*3`, 语象, ⚗️ all came back intact | pass |
| **A5** #1366 amortisation | answers correct: `PAYMENT: $9,979.09`, `BALANCE_36: $655,863.79`, `INTEREST_36: $165,110.97`; ended with `ANSWERS`; **17,786 completion tokens** — no loop to the 32,768 cap; TTFT **0.275 s**, total **138.6 s** (~128.6 tok/s decode); 0 `U+FFFD` | pass |
| **A6** #1384 thinking budget | `thinking_token_budget: 50` → **17,746 reasoning tokens** (and the byte-identical answer of A5 at `temperature 0`) — the budget is ignored at this pin | recorded as expected (#1384), not a lane failure |
| **A7** #1387 structured output | median TTFT **structured 0.457 s** vs **plain 0.213 s** = **2.14×**; per-repeat structured 0.826 / 0.434 / 0.457, plain 0.209 / 0.213 / 0.213; structured content is valid JSON (`{"sku":"A-1042","qty":7,"weight_kg":12.5}`, `finish_reason stop`) | pass (≈2× as expected) |
| **A8** steady state | memguard **active** on all four; swap used **0** everywhere (16 GiB partition, unused); real-OOM phrases (`out of memory\|oom-kill\|killed process`, 2 h window): **0 ×4**. `MemAvailable`: head **22,435 MB** before A10 → min **22,219 MB** during (05:54:19Z sample) → **~22,300 MB** after; workers 23,991 / 24,314 / 24,311 MB | pass |
| **A9** errors / Xid | `Traceback\|EngineDeadError\|msgspec.ValidationError`: **0 on all four**; `xid (13\|43\|79\|119)` in 24 h: **0 on all four**. The TileLang line `process-based prepare fell back to threads` appears **once** in the cold-compile capture (`logs/20261209-230120-spark-0f0b-spark-ds41f.log` line 250) — designed fallback, recorded and not chased; the warm boots print none | pass |
| **A10** ~993K prefill | `usage.prompt_tokens` = **1,012,108** (built from 4,400,000 chars of varied English); TTFT **143.9 s**, total **144.1 s**; head `MemAvailable` min **22,219 MB** — no dip worth calling pressure; **engine survived** (`GET /v1/models` 200 immediately after) | pass — did not die at any token count |
| **A11** decode sample (post-warm, 62 min) | c1 **92.96 tok/s**; c8 per-request median **51.5 tok/s**, aggregate **≈343 tok/s** (1,024 tokens / 2.985 s wall), c8 median TTFT 0.448 s | recorded; no target |

Nothing was sent with `prompt_logprobs` or `echo`+`logprobs`; nothing mounted more than 67 images;
no `--change-shape`, no second lane, no commits or edits on any node.

---

## 4. B1 — the `#1391` copy-draft A/B, and the decision

**Change made on `dev` from the workstation** (`31dc04e`, pushed): `RECIPE_COPY_DRAFTS` in
`dev-tools/vendor/appliers/site-values.py` (default **unset**, block emitted only when set —
follow-up `ad46f23`) and the matching `"speculative": {"copy_drafts_max_drafts": 30}` block in
`shapes.tp4-ring-4k`. Static verification before committing: `bin/spark doctor` → **configuration
OK**; `render spark-0f0b` → `…,"copy_drafts_max_drafts":30,"adaptive_verification_c1_concave":true`
— the block re-renders and the c1-concave flag is kept. Reproducibility proved in a scratch run: with
`RECIPE_DEPLOY_BRANCH=dev RECIPE_COPY_DRAFTS=30` the applier reproduces the committed block byte for
byte; with the knob unset it omits it.

**The knob took** (not assumed): boot #2's engine argv prints
`'speculative_config': {... 'copy_drafts_max_drafts': 30, 'adaptive_verification_c1_concave': True}`.

| | BEFORE (boot #1, `34475f2`, no block) | AFTER (boot #2, `31dc04e`) |
|---|---|---|
| KV line | 10,394,503 tokens / **9.91×** | **12,032,860 tokens / 11.48×** |
| vs 1120/1126's 12,033,690 / 11.48× | −13.6 % | **−830 tokens = −0.007 %** (the padding is gone) |
| gain | — | **+15.77 %** (handoff expected ≈+13.8 %, ≈11.8 M / ≈11.3× — the measured landing is slightly better and sits on the 1120/1126 line) |
| ready time | +83.9 s | **+317.1 s** (JIT recompile of the affected kernels, as expected) |
| steady `MemAvailable` | head 22,435 / min-during-A10 22,219 MB | head **22,697–22,755 MB** post-ready; workers 24,089 / 24,434 / 24,423; memguard active ×4, swap 0, OOM phrases 0 |
| c1 decode (post-warm) | 92.96 tok/s | **92.96 tok/s** — no change |
| c8 per-request | 51.5 tok/s | **63.05 tok/s** (+22.4 %) |
| c8 aggregate | ≈343 tok/s | **≈434 tok/s** (+26.6 %) |
| c8 median TTFT | 0.448 s | **0.331 s** (−26.1 %) |
| A2 / A5 spot checks on boot #2 | — | A2 coherent, 0 `U+FFFD`; A5 same three answers, TTFT 0.282 s, total 130.2 s (~136.9 tok/s) |

**Decision: keep 30.** The capacity reproduces to within 830 tokens of the 1120/1126 reference line,
and decode did not regress on either cell — c1 is unchanged and c8 improved on both per-request rate
and TTFT. The commit stands; nothing was reverted. (c1 is informational per the bench rules; the c8
aggregate is the discriminator, and it moved in the favourable direction.)

---

## 5. B2 — restart idempotence

`./bin/stop.sh` (10.1–11.1 s, logs captured for all four ranks into `logs/`, then verified removal)
and `./bin/start.sh`:

- ready **+83.2 s** (warm, matches the ~2 min expectation and boot #1's 83.9 s);
- KV line **identical to B1**: `12,032,860 tokens / 11.48×`;
- `docker ps -a`: exactly **one** `spark-ds41f` per node, no stopped container left behind (the head's
  second container is the deliberate `model-name-proxy`);
- **0** Tracebacks / EngineDeadError / msgspec on that boot and on the hand-back boot, all four ranks.

---

## 6. B3 — the ring check: recorded as unexecutable under this run's rules

- `site/gate-gid-slot.sh` run **from the head**: **PASS** — one IPv4 RoCE v2 GID on each of the four
  routed PFs on all nodes (`rocep1s0f0` 10.10.3.4, `rocep1s0f1` 10.10.4.4, P2 views +2). Run from a
  worker it fails at cross-node SSH trust (`Host key verification failed` / `Permission denied`), which
  is an artifact of running it off the head, not a fabric problem.
- The plan renders correctly for all four ranks: `--name=spark-collective-probe`, `--memory=12g`,
  `entrypoint=/usr/bin/timeout … 600s python3 /probe.py --rank N --world-size 4 --master-addr
  10.69.43.170 --master-port 29999`, with the ring env and per-neighbour `SPARKNET_ROCE_PEER_HCAS`.
- **It was not run.** At this pin `bin/spark topology probe` takes no `--apply` (only `-h`,
  `--master-port`, `node`; `--apply` exists on `site shape`, `cluster` and `candidate`), so the probe
  can only be executed by running the rendered `docker run` on each node — which this run's rules
  forbid (`Only ./bin/start.sh, ./bin/stop.sh, bin/spark PLANS and the probe, and HTTP`). The probe
  also needs all four ranks up at once (world-size 4), so a one-node plan is not a valid run either.
  Recorded as a gate that could not be executed, not as a pass and not worked around. **G5/G9 remain
  unanswered for good** until the owner runs the probe or names an allowed path for it.

---

## 7. Phase C — not touched

No flip-back commit, no `dev-tools/promote-to-prod.sh` run, nothing pushed to `main`, no node
re-sync, no `cluster sync`. The only commits in this run are the two `dev` commits named in §4
(`31dc04e`, `ad46f23`) plus this report and its `research.md` entry. `deployment.branch` and
`DEPLOY_BRANCH` were left at `dev` on purpose — the flip-back is the owner's. The lane is handed back
serving `spark-ds41f:1209` from `dev` @ `31dc04e` on all four nodes (boot #4, +81.7 s), with the B1
decision in its tree.

---

## 8. Anomalies and open items

- **B3 is the only open gate** (§6). It needs either an owner-run `docker run` per node or a rule
  change; nothing else in Phase A or B was left unrun.
- The applier is **not idempotent when re-run on an already-applied tree**: it appends its site note
  again to `shapes.tp4-ring`'s `notes`. Caught before committing and reverted; worth a guard if the
  applier is ever expected to be re-run in place.
- A3's first attempt came back with an empty tool-call name because of my own stream parser (it read
  `delta.tool_calls[].name` instead of `…function.name`); the lane's streamed tool call was correct —
  recorded so the earlier shape is not mistaken for a lane fault.
- A4's first run spent its whole 320-token budget on reasoning, so the emoji/CJK strings appeared only
  in the reasoning stream; the 700-token run shows them in the answer too. Both 0 `U+FFFD`.
- Boot #2 took 317 s rather than ~84 s because the shape change forced a JIT recompile of the affected
  kernels — expected, and B2 then proved the steady-state warm boot is back at ~83 s.
- The retired-lane untracked debris the previous report recorded on the nodes is no longer present;
  all four checkouts are clean at `31dc04e`.
