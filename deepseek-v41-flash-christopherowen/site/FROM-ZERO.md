# FROM-ZERO — rebuild this lane on four wiped DGX Sparks

Everything here runs from **this recipe's directory alone**. No sibling recipe is read, and
none needs to exist. Routine start/stop is `./bin/start.sh` / `./bin/stop.sh` — this runbook
is for a rebuild.

> **Blast radius.** **[REBOOT]** = needs a reboot. **[DISRUPTIVE]** = stops a serving lane or
> restarts a host service. Do not run this with another lane serving: every lane uses all
> reserved GPUs and binds `:8000`.

## 0. What you need

| | |
|---|---|
| nodes | four DGX Spark (GB10, 128 GB unified), DGX OS 26.09.2 or later — as in `site/fabric/cluster.env` (`NODES`) |
| network | four QSFP56 cables, switchless ring rank0→1→2→3→0 |
| mgmt | `wlP9s9` (10.69.43.0/16) reachable from the head; passwordless SSH head→workers as one user with passwordless `sudo` |
| disk | ≈480 GiB per node (weights + Engram tables read from disk + caches); the **build host** also needs 64 GiB free memory |
| kernel | upstream's pinned pair (`upstream/config/kernel-trial.json`): **`7.0.0-1019-nvidia-64k`** (64 KiB pages, `kho=off`, driver `580.178.04`, memory saver) for `tp4-ring`, or the retained **`7.0.0-1019-nvidia`** 4 KiB fallback for the parked `tp4-ring-4k` (MOK enrollment pending). The 6.17.0-1032-nvidia pin retired 2026-12-11 (§2 of the run ledger) |

## 1. Host baseline — per node

Upstream's narrow management-plane policy (watchdog, SSH protection, bounded boot gate,
headless boot). It never stops a serving container and never reboots on a network outage.

```bash
cd upstream
scripts/host-recovery check      # read-only; prints what differs
scripts/host-recovery apply      # [DISRUPTIVE] reboots only on a real system stall afterwards
```

The `splash` change takes effect at the next reboot: **[REBOOT]**.

**Do not** apply upstream's "management port off wireless" recommendation — this site's
management network *is* the wireless `wlP9s9`. `sudo nmcli radio wifi off` would cut the
cluster off.

## 2. Host baseline: 64 KiB kernel, swap, memory saver, fan control

Target state: upstream's qualified host (`upstream/config/kernel-trial.json`) — kernel
`7.0.0-1019-nvidia-64k` (five packages @ `7.0.0-1019.19~24.04.2`), driver `580.178.04`,
`kho=off` on the command line (`nvidia-spark-grub-kho`, shipped by DGX OS 26.09.2), the
16 GiB `/swap-64k.img` + memory policy, the signed memory saver, fan control. One node at a
time, workers first; the retained 4 KiB kernel `7.0.0-1019-nvidia` stays installed as the
rollback on every node.

With **Secure Boot on**, the two DKMS modules need one MOK enrollment per node at a firmware
console (work order §5.1: stage with `mokutil --import`, reboot, **Enroll MOK → Continue →
Yes → password → Reboot**). Until that is done the lane is PARKED: boot the fallback kernel
and serve `tp4-ring-4k` (`RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30` regenerates the
site tree; `site/lane.env` carries `SHAPE_UNQUALIFIED=1`).

```bash
cd upstream
# 0) DGX OS 26.09.2 uniform, firmware flashed (fwupdmgr), chrony without rtcsync:
sudo scripts/configure-time-sync                      # EC clock-write latch cause removed
# 1) 64 KiB kernel + GRUB pin (needs nvidia-spark-grub-kho; driver 580.178.04 first — the
#    archive's +2 modules package strictly bounds nvidia-kernel-common-580 == 580.178.04,
#    see site/fabric/scripts/node/host/driver-align-178.sh):
sudo bash ../site/fabric/scripts/node/host/driver-align-178.sh
sudo bash ../site/fabric/scripts/node/host/kernel-align-64k.sh .
sudo apt-get install -y linux-image-7.0.0-1019-nvidia  # the retained 4 KiB rollback
sudo reboot                                            # [REBOOT] — boot the 64 KiB entry
uname -r; getconf PAGESIZE; grep -o kho=off /proc/cmdline
# 2) swap + memory policy:
sudo scripts/configure-swap                            # /swap-64k.img, THP never, 45166
# 3) fan control, then the memory saver — both need the enrolled MOK key (Secure Boot):
sudo scripts/install-fan-control                       # stages the key; re-run after enrolment
sudo scripts/install-memory-saver                      # refuses until the key is enrolled
cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables   # Y
```

Gate values (upstream `docs/setup.md` §2 check): `getconf PAGESIZE` → `65536`, packing `Y`,
`/swap-64k.img` active, `spark-ds41f-kernel-memory.service` active, `kho=off` on
`/proc/cmdline`. Rollback: boot the retained `7.0.0-1019-nvidia` entry (GRUB pin file
`/etc/default/grub.d/zz-spark-kernel-trial.cfg`), serve `tp4-ring-4k`; the memory service
activates the matching swap and stock UVM loads (upstream `docs/setup.md` §"Revert the
64 KiB kernel").

## 3. Fabric — [DISRUPTIVE]

This recipe carries its own copy of the shared fabric facts and the committed netplan under
`site/fabric/` (identical contract to the other three lanes).

```bash
cd site/fabric
bash scripts/render-netplan.sh --check           # committed == rendered
bash scripts/deploy-host.sh --check --etc        # read-only audit of /etc

sudo cp netplan/<node>/40-cx7.yaml /etc/netplan/40-cx7.yaml
sudo cp netplan/<node>/tp4-fabric-iptables.env /etc/default/tp4-fabric-iptables
sudo netplan try                                 # 120 s auto-rollback
sudo systemctl daemon-reload && sudo systemctl enable --now tp4-fabric-iptables
```

All four PCIe views are addressed; **this lane advertises two** (`rocep1s0f0`, `rocep1s0f1`)
because a ring has one spare rail per neighbour and sparknet refuses four PFs on a ring.
Then:

```bash
bash preflight.sh                                # host contract; prints CONTRACT_DIGEST
../../site/gate-gid-slot.sh                      # exactly one IPv4 RoCE v2 GID per routed PF
```

The NCCL library this lane uses is **inside its image** (`local.spark-ds41f.nccl.tree`).
Nothing is installed at `~/.local/lib/nccl-patched*` for this lane; the host four-PF library
remains for the other lanes and `preflight.sh` still verifies it as host state.

## 4. Site configuration and weights

```bash
cd upstream
python3 bin/spark doctor                         # configuration OK
```

The model is the already-present HF cache snapshot
`models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/1bae0e10…` mounted read-only at
`/hub`; there is **no materialization step** in this lane (unlike the SGLang lane's hardlink
tree). Verify per node:

```bash
ls ~/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/1bae0e10*/ | wc -l
```

## 5. Image — on the head, with the lane down

```bash
cd upstream
python3 bin/spark build prepare                  # fetches the pinned sources, applies 19+14+4+2+1 patches
python3 bin/spark build check                    # verifies patch heads/trees
free -g | sed -n 2p                             # need >= 64 GiB MemAvailable
python3 bin/spark --cluster-config config/cluster.json build image --apply
python3 bin/spark --cluster-config config/cluster.json build distribute --apply
```

Needs no `spark-ds41f`/`^dsv41-` container running and ≥64 GiB free memory. The 1209 build also
pulls its base image (`docker.io/vllm/vllm-openai@sha256:9e55ab45…`) and compiles the
`packages/spark_ds41` wheel in-image, so give it network and time. Distribution
streams the image over the management link (~30 GB ≈ 6 min/node) and re-checks content
identity per node. The result must carry six tree labels equal to
`releases/spark-ds41f-1209/cluster.json`'s `expected_labels` (see `site/lane.env`
`EXPECTED_LABELS`).

## 6. Serve

```bash
cd ../            # the recipe directory
mkdir -p upstream/cache     # the tooling mounts {checkout}/cache rw and refuses an absent source
./bin/start.sh --dry-run
./bin/start.sh
```

`cluster start` defragments memory, arms a startup memguard, launches **workers 1–3 in parallel then rank 0**,
waits for `/v1/models`, then swaps to the steady memguard. Expect 4–10 min cold — measured on the
first bring-up: **1534 s** for the first-ever run on these nodes (full JIT/autotuning), ~150 s for
warm restarts afterwards (the caches are host bind-mounts under `upstream/cache`, so the `mkdir`
above is also what keeps a rebuild warm).

Before the first start, check the modes survived the vendor pass — the node tooling runs these by
path, and upstream pins them `100755`:

```bash
git ls-files -s -- bin scripts | grep -v '100644'      # expect: bin/spark + the executed scripts/*
```

## 7. Gates — within minutes of `/v1/models` 200

- one name `deepseek-v41-flash`, `max_model_len` 1,048,576;
- a chat round-trip and a forced tool call with `chat_template_kwargs:{"thinking":true}`;
- emoji/CJK probe → 0 × U+FFFD;
- per rank: 0 `NCCL WARN`; the channel lines (they only appear with `NCCL_DEBUG=INFO` — this shape
  sets no `NCCL_DEBUG`, so a normal boot prints none; run the collective probe with it if you need
  the D11 confirmation); only `rocep1s0f0`/`rocep1s0f1` used;
- the boot log's `GPU KV cache size` / `Maximum concurrency` lines, and `SpecDecoding`
  acceptance > 1;
- one ~993K-token prefill with MemAvailable recorded before/after;
- `bin/start.sh` from another lane **refuses** while this one serves.

## 8. Known-bad signatures

| symptom | cause |
|---|---|
| `cluster start` refuses "no release benchmark qualifies this shape" | expected: `--unqualified-shape` (already in `bin/start.sh` via `site/lane.env`) until our own run is promoted |
| a routed PF has 0 or 2 IPv4 RoCE v2 GIDs | `site/gate-gid-slot.sh` names it; fix the netplan, never tune around it |
| `cluster sync` says "the deployed commit does not carry it" | the `profile_committed()` patch was lost — see `upstream/VENDORED-AT.md` |
| `doctor`: "tracked secret-like path" | the node map was renamed to `*.local.json`; keep `config/nodes-ring4.json` |
| `build prepare`: missing patch | the closure was hand-edited; regenerate it |
| image build refuses | ≥64 GiB free memory and no `spark-ds41f` container |
| `Permission denied` running `bin/spark` or `scripts/memguard*.sh` on a node | the vendor pass committed the tree `100644`; upstream pins the executed paths `100755` (the 1209 tree carries all 130 of them). Restore modes with `git update-index --chmod +x`, push, pull — see `upstream/VENDORED-AT.md` step 4. Do not chmod on the node |
| `rw mount source is unavailable: …/upstream/cache` | `{checkout}/cache` must exist on every node before the first start; `cluster sync` creates it at 1209, older pins need the `mkdir` above |
| `cluster start` refuses: "the nodes run different kernels" | new at 1209: every rank must report the same `uname -r` and page size; boot them all into the same entry of the pinned pair (`7.0.0-1019-nvidia-64k`, or the retained `7.0.0-1019-nvidia` while parked) |
| `shape tp4-ring-4k: unset belong to every shape, not one` | `unset` is an arm-overlay key, not a shape key (`scripts/recipe.py:58`, rejection at `:166`); measure an unset arm by deleting the key from the extended shape |
| NCCL hangs / QP RTR timeout | fabric wiring — `site/fabric/preflight.sh` first |
| the container exists from a previous run | `./bin/stop.sh` (captures logs, removes) |
| boot reads slow | JIT warm-up; never bench cold |

## 9. What is deliberately NOT here

- **No cross-lane coordination** — `./bin/start.sh` refuses while anything else serves
  (`bin/guard.sh`, fail-closed), and `./bin/stop.sh` captures logs then removes this lane's
  containers.
- **No performance baselines** — they live in the `dev` branch's `research.md` with dates and caveats.
- **No upstream-unqualified shape claim on `tp4-ring`** — it is upstream's own qualified shape
  (its 1209 suite receipt). The `tp4-ring-4k` rollback remains unqualified (`--unqualified-shape`)
  until this site promotes a bench run.