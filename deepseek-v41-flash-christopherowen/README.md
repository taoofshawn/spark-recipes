# deepseek-v41-flash-christopherowen — operations README

DeepSeek-V4.1-Flash **1017 release**
([`deepseek-ai/DeepSeek-V4.1-Flash-1017`](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017)
@ `1bae0e10`, MIT) served on the **4-node switchless ConnectX-7 ring** by
[`christopherowen/spark-ds41f`](https://github.com/christopherowen/spark-ds41f) — vLLM
(TP4) + sparknet one-shot ring collectives + the TileLang kernel family. Stock weights, zero
weight modification, no separate drafter (DSpark/Engram live inside the checkpoint).

This is the **second** DeepSeek-V4.1-Flash lane in this repo. It differs from
`deepseek-v41-flash-tp4-switchless` (SGLang/knapcio) in engine, transport
(`oneshot-ring4` + in-image NCCL vs the host four-PF lib) and shape. **Both serve the same
model name**, so switching between them needs no proxy edit.

| | |
|---|---|
| upstream pin | **`spark-ds41f-1126`** → commit `890f8654` (`VENDORED-AT.md`) |
| vendored | in-repo under `upstream/` (closure-only tree; 1,488 files after the site layer) |
| image | `spark-ds41f:1126`, built locally by `upstream/bin/spark build image` |
| shape | `tp4-ring-4k` — 1M ctx / 16 seqs / 8,192 batched / KV 10.5 GiB, stock 4 KiB kernel |
| control | `./bin/start.sh` → `upstream/bin/spark --cluster-config config/cluster.json cluster start` |
| endpoint | `http://10.69.43.170:8000/v1`, model `deepseek-v41-flash` |
| container | **one name on every node: `spark-ds41f`** (not per-rank) |

## This lane is not the qualified upstream shape

Upstream's promoted four-node shape is `tp4-ring` (32 seqs / 16.5 GiB KV / 64 KiB kernel +
memory saver). This site runs the **externally reported** 4 KiB variant that
`docs/setup.md` records for our exact host (`6.17.0-1032-nvidia`, Secure Boot on, no memory
saver): 16 seqs, 8,192 batched, 10.5 GiB KV. Consequence: **no release benchmark qualifies
it**, so `cluster start` needs `--unqualified-shape` until our own run is promoted (that flag
is baked into `bin/start.sh` via `site/lane.env`). See `research.md` D5.

**Why 4 KiB and not the 64 KiB kernel — and it is not for sibling compatibility.** Each recipe
in this repo says which kernel and page size *it* requires; nothing is shared. Two independent
reasons keep us on 4 KiB:

1. **The host baseline is a repo-wide, measured pin.** `6.17.0-1032-nvidia` was chosen because
   the 7.x line breaks switchless-ring NCCL/RoCE (`ibv_reg_mr_iova2` ENOMEM → OOM deadlock,
   forum 383023 / 381911). The kernel packages are `apt-mark hold`-ed on all four nodes, and
   the host is shared by every lane. Upstream's *qualified* `tp4-ring` wants
   `7.0.0-1019-nvidia-64k` **plus** the out-of-tree `dgx-spark-memory-saver` DKMS module — i.e.
   a different kernel line than this cluster runs.
2. **Our 4 KiB shape is upstream's own documented fallback**, not an invention. `docs/setup.md`
   calls it "the shortest path to a running service: it needs no kernel change and no
   out-of-tree module", and records an external site on **exactly our kernel** (`6.17.0-1032`,
   Secure Boot, no saver) holding 18–21 GiB free per node through a 993K prefill. Upstream also
   ships `tp3-triangle-4k` as a first-class 4 KiB shape. The cost is stated: 64 KiB + saver
   recovers ~1.8 GiB per node, which is what pays for 32 seats / 16.5 GiB KV.

A 64 KiB kernel *is* available for our line (`linux-image-6.17.0-1032-nvidia-64k` =
`6.17.0-1032.32` in `noble-updates`), so this is a choice, not a constraint — but the memory
saver is pinned to the `7.0.0-1019-nvidia-64k` candidate, so adopting the qualified shape means
**both** a kernel-line change and an out-of-tree DKMS module on a host that is currently
serving. That is a separate, reboot-heavy piece of work with a measured claim attached, not a
side effect of a re-vendor.

## How this recipe differs from upstream

**12 files differ from the pin; 1,481 are byte-identical.** Six are added by this site (O1–O4
and the S1 sparknet patch), six are upstream files edited in place, and two upstream defaults
are deliberately not inherited.

### Ours, outside the vendored tree

| | what | why |
|---|---|---|
| `bin/{start,stop,guard}.sh` + `site/lane.env` | the recipe's control surface | upstream refuses only its *own* container names; this repo needs one lane at a time across **all four** lanes, and a stop that captures logs then **removes** containers |
| `site/fabric/` | host fabric facts, committed netplan, preflight, NCCL identity check | the switchless ring's netplan/MTU/GID contract is site infrastructure, not a serving concern |

### Ours, added inside the vendored tree

| | file | why |
|---|---|---|
| O1 | `config/nodes-ring4.json` | our ring map, **2-PF subset per neighbour**. Cannot be `*.local.json` (upstream's secret scan fails tracked ones) and cannot be `config/nodes.json` (the 3-node default `cluster sync` rewrites). |
| O2 | `spark_ds41f/config.py` (`-- .` on two git calls) | vendored under `spark-recipes`, so upstream's repo-wide dirty check and secret scan would see every *other* recipe. |
| O3 | `spark_ds41f/cluster.py` (`profile_committed`) | git resolves `REV:path` from the repository **top level**; here the upstream tree is a subdirectory, so the probe was always false and the first `cluster sync` aborted. |
| O4 | `config/site.json` (`git add -f`) | names the shape this site is cabled as. Git-ignored upstream; without it the site's shape never reaches the nodes. |
| S1 | `experiments/…/candidate-55/sparknet/0004-…patch` + the sparknet `series` | the **WFET doorbell park** (`SPARKNET_ROCE_WFE=1`): measured −19.6 W four-node (−5.1 %) with no latency cost. Site addition, not upstream work. 1126's sparknet v0.6.0 is *zero-patches* upstream, so this patch is re-applied on top of it. |

### Upstream files we rewrite (site values, not patches)

| file | what |
|---|---|
| `config/cluster.json` | home, deployment (this repo, `main`, our path), master addr/port, sockets on `wlP9s9`, GID pin dropped, served name `deepseek-v41-flash`, **added `tp4-ring-4k`**, default shape, S1's env keys. The 4 KiB allocator sits on `tp4-ring-4k` only: it `extends` `tp4-ring`, so a value on the base would change the qualified 64 KiB shape |
| `upstreams.lock.json` **and** `manifests/sources/2026-11-26-…-source.json` | the sparknet re-pin: `patch_series`/`patch_head`/`expected_tree`/`patchset_sha256`/`patch_count` for S1 (both files, or `doctor` reports a fingerprint mismatch) |
| `experiments/…/candidate-55/sparknet/series` | upstream's file lists 0001–0003; ours lists **only 0004**, because v0.6.0 upstreamed those three |

### Deliberately NOT inherited from 1126

| upstream change | why we keep the old value |
|---|---|
| `PYTORCH_CUDA_ALLOC_CONF` drops `expandable_segments:True` | 1126 dropped it because `tp4-ring` is a 64 KiB-page kernel where vLLM 0832's contiguous-pool path takes over. Our shape is 4 KiB pages, where 0832 **skips** by page size and its 4 KiB counterpart is still an **open PR** upstream (#1348). We keep `expandable_segments:True` on `tp4-ring-4k`. |
| `glp` block (steered second model name) | this lane serves one name; the vector is a gated download and every node needs it. Removing the block is the documented "site does not serve the steered name" position, and 1126 degrades it to a warning rather than a refusal. |
| fan-control / lldpd requirements | not installed on these four nodes; 1126 makes both warnings. |

Anything not in these tables — the engine, the 742 vLLM patches, sparknet, TileLang, the
kernel families, the scheduler, the guards, the CLI — is upstream's, unmodified.

## Cluster map

| rank | node | mgmt IP | role |
|---|---|---|---|
| 0 | `spark-0f0b` | 10.69.43.170 | head — API `:8000`, `cluster start` runs here |
| 1 | `spark-6d14` | 10.69.43.171 | worker |
| 2 | `spark-6d90` | 10.69.43.172 | worker |
| 3 | `spark-6d24` | 10.69.43.173 | worker |

Ring fabric: the shared four-PF netplan (10.10.1.x–10.10.4.x + P2 views), MTU 9000. **This
lane advertises two of the four addressed PFs** (`rocep1s0f0`, `rocep1s0f1`) — one HCA per
neighbour, which is what sparknet's ring4 map allows. The host keeps all four (shared netplan;
`site/fabric/preflight.sh` still verifies the four-PF contract).

## Start / stop

Both run **on the head node**, from this recipe's directory in the nodes' checkout
(`~/code/spark-recipes/deepseek-v41-flash-christopherowen`).

```bash
./bin/start.sh --dry-run     # guard + site-drift assertion + the exact command
./bin/start.sh               # guard, then cluster start --apply --replace --unqualified-shape
./bin/stop.sh                # capture 4 logs -> cluster stop --remove --apply --parallel -> verify
```

`bin/start.sh` refuses while anything else serves (`bin/guard.sh`, fail-closed; it knows all
four lanes' container names). `bin/stop.sh` captures `docker logs spark-ds41f` from **every**
node into `logs/` *before* removing the containers — this lane keeps its only log there.

`cluster start` defragments memory, arms a startup memory guard (5 GiB / 0.25 s), launches
**rank 3 → 2 → 1 → 0**, waits for `/v1/models` (timeout 3600 s), then swaps in the steady guard
(3 GiB / 2 s). The guards are systemd units: `spark-ds41f-memguard.service` per node.

## Gates (before any measurement)

```bash
site/gate-gid-slot.sh          # every routed PF carries exactly ONE IPv4 RoCE v2 GID
site/fabric/preflight.sh       # host fabric contract (read-only; safe while serving)
```

Then, after `/v1/models` is 200: identity (`deepseek-v41-flash`, ctx 1,048,576), a chat
round-trip, a forced tool call with thinking on, an emoji/CJK corruption probe, 0 `NCCL WARN`
in all four logs, and one ~993K-token prefill. `research.md` holds the measured receipts.

## Things that bite

| symptom | cause / fix |
|---|---|
| `cluster start` refuses: "no release benchmark qualifies this shape" | expected — this lane is `--unqualified-shape` until our own run is promoted (`site/lane.env` `SHAPE_UNQUALIFIED=1`) |
| this lane starts beside a GLM lane | upstream's own interlock only knows `spark-ds41f`/`^dsv41-`. The refusal is **this recipe's** `bin/guard.sh`; never run `upstream/bin/spark` by hand |
| `cluster sync` says "the deployed commit does not carry it" | the `profile_committed()` site patch was lost in a re-vendor — see `VENDORED-AT.md` |
| `doctor` says "tracked secret-like path" | the node map was renamed to `*.local.json`; it must stay `config/nodes-ring4.json` |
| `build prepare` reports a missing patch | a re-vendor dropped part of the closure — regenerate with the closure script, never hand-copy |
| NCCL "invalid usage" right after start | a routed PF lost or gained an IPv4 RoCE v2 GID — run `site/gate-gid-slot.sh` |
| image build refuses | needs ≥64 GiB MemAvailable and no `spark-ds41f`/`^dsv41-` container: stop the lane first |
| boot log says the engine found a *different* container | `cluster start` refuses to replace an engine from another profile; that is correct — use that profile's own stop |

## Docs in this recipe

| file | contents |
|---|---|
| `research.md` | provenance, dated changelog, decisions, gate receipts, watchlist |
| `site/FROM-ZERO.md` | four wiped nodes → served lane, from this recipe alone |
| `upstream/VENDORED-AT.md` | the pin, the four site patches, and how to re-apply them |
| `upstream/docs/` | upstream's own docs (`setup.md`, `switchless-topology.md`, `memory-profiles.md`, …) |