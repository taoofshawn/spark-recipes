# HANDOFF — finish the `spark-ds41f-1209` validation on `dev`, then promote

**Supersedes `HANDOFF-ds41f-1209-bringup-20261209.md`**, whose first run is recorded in
`REPORT-ds41f-1209-bringup-20261209.md`. That run got the image built, synced and booted; it
stopped at its first gate failures, and several of those "failures" were **the handoff's gates
being wrong for this pin**, not the lane (see §7). This handoff splits the work by what it costs:

| phase | what it needs | who |
|---|---|---|
| **A** | the lane serving (no restart needed, but none forbidden) | any agent, now |
| **B** | restarts (~5 min warm each, the A/B may need a second) | any agent, in the same run |
| **C** | `dev` → `main` promotion | **owner**, then the agent does the node re-sync |

**The cluster is yours for this run.** The owner hands this prompt over only when the lane is free,
so **stop and restart the containers whenever the work needs it** — no permission step, no waiting
for a window. Two expectations rather than gates: do the no-restart gates first so a restart is
only spent when a gate or the A/B needs it, and record the KV line and the ready time for **every**
boot, because that per-boot record is the evidence the promotion rests on.

## State when this handoff was written (2026-12-09 00:10Z)

| | |
|---|---|
| lane | **serving `spark-ds41f:1209`**, container `spark-ds41f`, all four nodes up (warm boot) |
| nodes' checkout | `dev` @ **`34475f2`**, clean, re-attached to the branch after `cluster sync` |
| image | id `sha256:b5dab2dd782dd6144e36471729bdc9377c76c34dfccb92b1d34eb61b0b163743`, six labels ✓ |
| readiness | cold boot **+1559.7 s**, warm boot **+83.9 s**; `GET /v1/models` 200 |
| KV cache line | **`GPU KV cache size: 10,394,503 tokens, Maximum concurrency … 9.91x`** — the first 1209 measurement |
| memory, steady | `MemAvailable` ≈ 21–23 GiB on the head (98–99 GiB charged: GB10 unified memory); memguard `active`, 3 GiB steady threshold |
| JIT cache | `upstream/cache/spark-ds41f` ≈ 50 GB on the head (warm; do not clear) |
| fabric | gid gate **PASS**; preflight **ALL CHECKS PASS**, `CONTRACT_DIGEST=ebb97333…` |
| hold | `~/spark-hold.json` on the head names `agent-lead-ds41f-1209-bringup`; refresh or replace it when you take over |

## 0. Rules

- **Only `./bin/start.sh`, `./bin/stop.sh`, `bin/spark` plans, and HTTP requests to `:8000`.** No
  `docker run`, no `docker rm`, no `--change-shape`, no hand-edits on a node.
- **Restarting is allowed at any point in this run.** Spend restarts on reasons rather than reflex —
  every boot must record its own KV line and ready time — but no permission step exists.
- **Do not send `prompt_logprobs` or `echo`+`logprobs` to this lane** — #1356 kills the engine.
- **The 993K prefill (A10) can kill the engine** (#1036). That is acceptable in this run: capture the
  logs with `bin/stop.sh` and bring the lane back. Run it after the cheaper gates.
- **Never push `main` and never promote.** Phase C is the owner's.
- Capture `docker logs` before any retry; `bin/stop.sh` already does it on the way down.

## 1. Verify the state, take the window (read-only, 5 min)

On the head:

```bash
cd ~/code/spark-recipes && git status --porcelain --branch && git log -1 --format='%h %s'
docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}'
curl -s http://127.0.0.1:8000/v1/models | python3 -m json.tool | head -20
cat ~/spark-hold.json 2>/dev/null
df -h . | tail -1; free -g | sed -n 2p
```

Expect: `dev` clean at `34475f2`; `spark-ds41f` up on `spark-ds41f:1209`; the model listed with
`max_model_len 1048576`. If the container is not `spark-ds41f:1209`, stop and report — someone
changed the deployment.

Take the hold (`~/spark-hold.json` on the head) with your own holder name, `heartbeat`, and the
rule "1209 gates, A/B and restarts under handoff HANDOFF-ds41f-1209-gates-and-promotion-20261210";
remove it when you finish or hand back.

## 2. Phase A — gates against the serving lane

Run these against `http://10.69.43.170:8000/v1` (from the head, `127.0.0.1:8000`). Each row says
what to send and what to record. **Run them first because they need no restart** — but if one of
them kills the engine (A10 can), that is a normal outcome here: `bin/stop.sh` captures the logs and
`./bin/start.sh` brings it back.

| # | gate | how | pass / record |
|---|---|---|---|
| A1 | identity | `curl -s :8000/v1/models` | 200, `id: deepseek-v41-flash`, `max_model_len: 1048576` |
| A2 | prose chat | one `/v1/chat/completions`, `temperature 0`, `max_tokens 512`, a factual prompt | coherent answer, no `U+FFFD`; record the text |
| A3 | forced tool call | same endpoint with `"tools": [ … ]`, `"tool_choice": "auto"`, `chat_template_kwargs: {"thinking": true}` | a well-formed `tool_calls` entry with valid JSON arguments |
| A4 | decode probe | a prompt asking for ~200 tokens of mixed emoji + CJK + code | 0 × `U+FFFD` in the output |
| A5 | quality probe (#1366) | the amortisation request from issue #1366: *"An equipment and build-out loan of $850,000 at 7.25% APR, compounded and paid monthly, fully amortizes over 10 years with level payments. Compute the monthly payment, the remaining principal balance immediately after the 36th payment, and total interest paid in the first 36 payments. End with 'ANSWERS' then lines 'PAYMENT: <$>', 'BALANCE_36: <$>', 'INTEREST_36: <$>' (cents)."* with `temperature 0`, `max_tokens 32768` | ends `ANSWERS` / `PAYMENT: $9,979.09` / `BALANCE_36: $655,863.79` / `INTEREST_36: $165,110.97`; no loop to the cap |
| A6 | thinking budget (#1384) | the same call with `thinking_token_budget: 50` | record whether reasoning tokens exceed 50 — **expected at this pin: the budget is ignored** (#1384). Not a lane failure |
| A7 | structured output (#1387) | one `response_format: {"type":"json_schema", …}` call and one plain call of the same prompt length, 3 repeats each, `max_tokens 128` | valid JSON; record both median TTFTs (expect structured ≈2× slower: grammar rows cross the Wi-Fi control plane) |
| A8 | steady state | `free -g`, `systemctl is-active spark-ds41f-memguard.service`, `journalctl -k --since -2h \| grep -Eic 'out of memory\|oom-kill\|killed process'` on all four | memguard active; swap not growing; **0** real OOM events. Note: the KV boilerplate line contains the word "OOM" — grep for the phrases above, not for `OOM` |
| A9 | corruption / unhandled errors | on all four: `docker logs spark-ds41f 2>&1 \| grep -E "Traceback\|EngineDeadError\|msgspec.ValidationError"`; `journalctl -k --since -24h \| grep -Ei "xid (13\|43\|79\|119)"` | **0** matches. A `msgspec.ValidationError` is #1388 — report immediately, do not restart on your own |
| A10 | long prefill | build a ~993K-token prompt (≈3.5 M characters of varied English ≈ 0.99 M tokens; verify with the `usage.prompt_tokens` the API returns), `max_tokens 32`, `temperature 0`. Sample `MemAvailable` before, during (every 5 s), after | completes; record `prompt_tokens`, TTFT, `MemAvailable` min, and whether the engine survived. **This gate can kill the engine** (#1036): if it dies, `bin/stop.sh` captures the logs, `./bin/start.sh` brings the lane back, and the result is recorded as "died at N tokens" rather than judged away |
| A11 | throughput (optional) | after ≥30 min of serving, one `c1` and one `c8` decode sample (Sonar or a simple loop; record output tok/s) | record only; no target. Compare with the 1120 lane's receipts on `dev` (`site/bench/`) |

**Do not run:** any `prompt_logprobs` / `echo`+`logprobs` request (#1356); any request that
mounts >67 images (the profile's cap); any `--change-shape` or second lane.

## 3. Phase B — restarts and the A/B (do this in the same run)

Everything in Phase B costs a restart. Do it in one sitting after Phase A, and re-record the KV
line and ready time after each boot.

### B1 — the `#1391` copy-draft A/B (the one decision this window exists for)

The measured 1209 line is **10,394,503 tokens (9.91×)** against 1120/1126's **12,033,690
(11.48×)** at the same 10.5 GiB pool — a **−13.6 %** capacity loss caused by
`copy_drafts_max_drafts: 31` padding every KV block (#1391). With `30` the compressor ring is 32
rows instead of 64, the block stride drops back to its 1126 value, and the same pool should hold
**≈+13.8 %** more tokens (≈11.8 M, ≈11.3×). An external four-node site booted 30 clean (issue
#1386 comment).

1. **On the workstation**, on `dev`, make the change reproducible in the tooling, then the tree:
   - `dev-tools/vendor/appliers/site-values.py`: read `RECIPE_COPY_DRAFTS` (default unset). When
     set, add `"speculative": {"copy_drafts_max_drafts": int(RECIPE_COPY_DRAFTS)}` to the
     `tp4-ring-4k` shape, beside `sizing`.
   - `upstream/config/cluster.json`: the same `"speculative"` block in `shapes.tp4-ring-4k`, so
     `RECIPE_COPY_DRAFTS=30 python3 site-values.py config/cluster.json` reproduces the tree.
   - Verify statically before committing: `bin/spark doctor` → `configuration OK` and
     `render spark-0f0b` shows `"copy_drafts_max_drafts":30` (the recipe's `_with_speculative`
     re-renders it; the A/B mechanism was checked on 2026-12-10).
   - Commit on `dev` as `dsv41: A/B copy_drafts_max_drafts 30 (#1391 KV padding)` and push.
2. **On the nodes**: `git -C ~/code/spark-recipes pull --ff-only` (they are on `dev` and clean),
   then `cd deepseek-v41-flash-christopherowen && ./bin/stop.sh && ./bin/start.sh`.
3. **Record**: the new `GPU KV cache size:` line (expect ≈11.8 M / ≈11.3×), ready time, steady
   `MemAvailable`, then after ≥30 min one `c1`/`c8` decode sample and the A2/A5 spot checks.
4. **Decide**: keep 30 if the KV gain reproduces and decode does not regress beyond the run-to-run
   spread; otherwise `git revert` the commit. Either way the flip-back (Phase C) comes after, and
   the promoted tree carries whatever you decided.

### B2 — restart idempotence

`./bin/stop.sh && ./bin/start.sh` once more: ready in ~2 min warm, KV line identical to B1's, 0
Tracebacks, `docker ps -a` shows no stopped `spark-ds41f` left behind by the stop.

### B3 — the real ring check (lane down; replaces the retired-lane markers)

The old gates grepped for `Connected all rings` / `RouteFinal`, which belong to a host NCCL patch
this lane does not use. At this pin the model-free probe is `scripts/probe_collectives.py`, run per
node with commands rendered by `bin/spark topology probe`:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
python3 bin/spark topology probe <node>          # prints the rank's docker run
```

`topology probe` has no `--apply` at this pin, so executing it means running the rendered
`docker run --rm --name=spark-collective-probe` on each node with the lane stopped and all four
ranks up at once. **That run has its own handoff — follow
`HANDOFF-ds41f-1209-b3-collective-probe-20261210.md`** (it grants the one `docker run` allowance,
gives the start order and the pass criteria, and covers the restart afterwards). This is the gate
that actually proves the TP communicator across the ring; a pass closes G5/G9 for good.

### B4 — optional: image-copy speedup for future syncs

`cluster sync` copies the image over the Wi-Fi management link; the last sync took 767 / **5975** /
691 s. The head has direct CX7 links to ranks 1 and 3 and SSH works over them (verified
2026-12-10: `spark-6d14` = `10.10.1.2`, `spark-6d24` = `10.10.4.4`); rank 2 has **no** direct link
to the head. If the owner wants faster copies, add `transfer_host` to those two node-map entries
(upstream's `setup.md` documents it for bulk copies) in its own commit, re-sync, and record the
new copy times. Leave rank 2 on the LAN.

## 4. Phase C — flip-back, promotion, node re-sync

**Only after Phase A and B are reported and the owner has decided on B1.**

1. **Owner / workstation:** two-line flip-back on `dev` — `site/lane.env` `DEPLOY_BRANCH="main"`,
   `upstream/config/cluster.json` `"branch": "main"`; verify `bin/spark doctor` →
   `configuration OK` and `render spark-0f0b` **byte-identical** (the branch value appears in no
   launch); push. `dev-tools/promote-to-prod.sh` refuses while the tree still says `dev`.
2. **Owner:** promote `dev` → `main` and merge the PR.
3. **Agent, on the nodes, only when the owner says `main` carries the promotion:**

   ```bash
   cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
   ./bin/stop.sh
   git -C ~/code/spark-recipes fetch origin
   git -C ~/code/spark-recipes checkout main && git -C ~/code/spark-recipes pull --ff-only
   ( cd upstream && python3 bin/spark --cluster-config config/cluster.json cluster sync --apply )
   cd .. && ./bin/start.sh
   ```

   The image is unchanged (`spark-ds41f:1209`, same id, same six labels) — nothing rebuilds. Re-run
   A1, A2 and the KV line, plus A9, and compare the KV line with Phase B's.

## 5. Rollback (any point)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh                       # captures logs, removes containers
# on every node:
git -C ~/code/spark-recipes fetch origin
git -C ~/code/spark-recipes checkout main && git -C ~/code/spark-recipes pull --ff-only
./bin/start.sh                      # serves spark-ds41f:1120 again
```

`spark-ds41f:1120` is still on every node. If `main` has already been promoted and 1209 is bad,
check out the commit before the promotion (its sha is in the promotion commit's
`Promotion-Base:` trailer). Roll back **all four** nodes; mixed rank state is invalid.

## 6. Failure table (updated for what the first run actually hit)

| symptom | action |
|---|---|
| `bin/start.sh`: `wrong checkout: … is on "HEAD", this lane pins "dev"` | fixed in `bin/start.sh` at `34475f2`+: a detached HEAD at the tip of `origin/<branch>` is now accepted (`cluster sync` leaves nodes detached). If you see this message, the node is detached at some *other* commit — re-attach and report |
| `cluster sync` refuses "not published on origin/dev" | the tree and the branch disagree; check `grep branch upstream/config/cluster.json` and `git -C ~/code/spark-recipes rev-parse --abbrev-ref HEAD` |
| sync takes hours (one node) | expected over Wi-Fi (~5 MB/s on one leg; 5975 s observed). Let it finish; do not start a second sync. Optional speedup: B4 |
| `TileLang process-based prepare fell back to threads: … bits == 8 (32 vs. 8)` | **expected** at 1209 on cold compiles: `packages/spark_ds41/spark_ds41/tilelang/prepare.py` catches the process-compile error and falls back to threaded prepare by design (its docstring says so). Warm boots do not print it. Record it; do not treat it as a failure |
| `grep -Ei error` matches in the engine log | the criterion is too blunt — use A9's patterns (Traceback / EngineDeadError / msgspec / Xid) |
| `journalctl -k \| grep -Ei "xid (13\|43\|79\|119)"` hits | GPU fault: capture `dmesg`, the four logs, and report. At 16 seqs this should not happen; #1036/#1386 give the background |
| head log: `msgspec.ValidationError … got str` + `AsyncLLM output_handler failed` | #1388: a corrupt request's quarantine crashed the APIServer. Capture, restart, report the trigger |
| engine never reaches `/v1/models` (3,600 s) | capture `docker logs --tail 500` and the failed start's `logs/`; report. One retry at most |
| `Permission denied` on `bin/spark`/`scripts/*` | modes lost: `git ls-files -s …/upstream \| grep -c 100755` must be 130. Stop and report |
| a node has untracked debris in a retired lane's directory | **not a blocker** at this pin: the deploy gate is O2-scoped to `upstream/`. Do not "clean" someone else's files; note them in the report |

## 7. Gates: what this pin can actually prove

| old gate (first handoff) | status | replacement |
|---|---|---|
| G1 health, G2 model name | **pass** (first run) | A1 |
| G3 corruption probe, G4 tool call | never run | A2/A3/A4 |
| G5 ring health, G9 four rings | **unjudgeable** — grepped for markers of a host NCCL patch this lane does not use | B3 (`topology probe` + `probe_collectives.py`); day-to-day, 0 `NCCL WARN` + the gid gate + preflight digest |
| G6 memory ≥64 GiB | **wrong gate** — 64 GiB is the *build* requirement; steady serving on GB10 unified memory is ≈21–23 GiB `MemAvailable` with ~98 GiB charged | A8 (no OOM, memguard active) + A10 (993K prefill headroom) |
| G7 zero `error` matches | **too blunt** — catches the designed TileLang fallback | A9 (Traceback / EngineDeadError / msgspec / Xid) |
| G8 cache identity | **unexecutable** — named an SGLang-era module | A8 + the 1209 cache roots under `upstream/cache/spark_ds41f/jit/` |
| G10 no OOM | **false positive** — the KV boilerplate contains "OOM" | A8's phrase grep |
| G11 `max_tokens=1`, G12 993K prefill, G13 16×32K, G14 repeat c1 | never run | A2/A5 (short), A10 (993K), A11 (optional) |

## 8. Report

Same seven items as before, plus: the KV line from **every** boot in this run (cold, warm, B1,
B2, post-promotion) with its boot type; the B1 decision and the numbers behind it; the A10 result
including whether the engine survived; and an explicit statement that you stopped before Phase C
unless the owner told you the promotion was done.
