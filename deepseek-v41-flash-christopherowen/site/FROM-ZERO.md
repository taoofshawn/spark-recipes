# FROM-ZERO — rebuild this lane on four wiped DGX Sparks

Every recipe step here runs from **this recipe's directory alone**; no sibling recipe is read.
Host work is split across two repositories: §1 steps 0–1b run from the `ansible-sparks` checkout
(bootstrap, the play, and the per-node Wi-Fi profile); the rest runs here. Routine start/stop is
`./bin/start.sh` / `./bin/stop.sh` — this runbook is for a rebuild.

> **Blast radius.** **[REBOOT]** = needs a reboot. **[DISRUPTIVE]** = stops a serving lane or
> restarts a host service. Do not run this with another lane serving: every lane uses all
> reserved GPUs and binds `:8000`.

## 0. What you need

| | |
|---|---|
| nodes | four DGX Spark (GB10, 128 GB unified), DGX OS 26.09.2 or later — as in `site/fabric/cluster.env` (`NODES`) |
| network | four QSFP56 cables, switchless ring rank0→1→2→3→0 |
| mgmt | `wlP9s9` (10.69.43.0/16) reachable from the head; passwordless SSH head→workers as one user with passwordless `sudo`. The fixed addresses `10.69.43.170`–`.173` in rank order are DHCP reservations on the router at `10.69.0.1`; the canonical record is `ansible-sparks` `README.md` "Management addresses". A wiped node has neither the profile nor an address — first contact is console or temporary wired, then §1 step 0 and step 1b |
| disk | ≈480 GiB per node (weights + Engram tables read from disk + caches); the **build host** also needs 64 GiB free memory |
| kernel | upstream's pinned pair (`upstream/config/kernel-trial.json`): **`7.0.0-1019-nvidia-64k`** (64 KiB pages, `kho=off`, driver `580.178.04`, memory saver) for `tp4-ring`; the retained **`7.0.0-1019-nvidia`** 4 KiB fallback stays installed for the `tp4-ring-4k` rollback. The 6.17.0-1032-nvidia pin retired 2026-12-11 (§2 of the run ledger) |

## 1. Host baseline — per node

The host work is split across two repositories. A **wiped** node has no management address, no
`shawndo-dgx` profile, no SSH mesh and no passwordless sudo, so neither Ansible nor this recipe can
reach it. First contact is out of band; the play is never the first step. The order below mirrors
`ansible-sparks` `README.md` "Host bring-up order" steps 0–2.

**Step 0 — first contact (console or temporary wired), per node.** Give the node a management
address, then install the recipe's minimal access layer from this checkout:

```bash
./site/fabric/scripts/bootstrap-node.sh <alias> --rank <n> --check
./site/fabric/scripts/bootstrap-node.sh <alias> --rank <n> --apply --phase sudoers
./site/fabric/scripts/bootstrap-node.sh <alias> --rank <n> --apply --phase packages,etc,ssh-mesh,layout
```

The phase order is load-bearing: `sudoers` comes first because every later phase uses `sudo -n`;
then `packages`, `/etc`, the rank-0 SSH mesh and node layout. This vendored copy has **no
`autostart` phase** (upstream's phase 6 was removed; `PHASES_ALL` is
`packages sudoers etc ssh-mesh layout`), so do not pass one. See
`site/fabric/scripts/node/bootstrap/README.md`.

**Step 1 — the `ansible-sparks` play, all four nodes, no Wi-Fi flag.** From the `ansible-sparks`
checkout on the operator host:

```bash
ansible-playbook -i inventory.yml playbook.yml --vault-password-file .vault-pass
```

This applies the management-plane policy (byte-identical files), the headless masks, the
timezone/journald/NVMe baseline and the CPU/GPU clock units. It deliberately leaves `wlP9s9` alone
so it cannot bounce the link it is running over. `host_parity_strict` is `true`: a `--limit` run
reports that it cannot prove fleet parity, so run this step without a limit.

**Step 1b — the Wi-Fi profile, one node at a time.** A wiped node has no `shawndo-dgx` profile. Run
the play again with the role enabled, limited to one node, from console or a temporary wired link:

```bash
ansible-playbook -i inventory.yml playbook.yml --vault-password-file .vault-pass \
  -e wifi_provision=true --limit spark-0f0b.shawndo.intra
```

Repeat for each node. **The link re-associates**, so the controller's SSH session to that node drops
and must reconnect; never run this through the link it is recreating. The fixed addresses
`10.69.43.170`–`.173` are the router's DHCP reservations; the canonical record is `ansible-sparks`
`README.md` "Management addresses".

**Step 2 — the recipe's management-plane policy only.** The play already installed the
`host-recovery` files; this adds the `splash` drop-in and runs `update-grub`. It never stops a
serving container and never reboots on a network outage.

```bash
cd upstream
scripts/host-recovery check      # read-only; prints what differs
scripts/host-recovery apply      # [DISRUPTIVE] adds the splash drop-in; reboot applies it
```

The `splash` change takes effect at the next reboot: **[REBOOT]**.

**Do not** apply upstream's "management port off wireless" recommendation — this site's
management network *is* the wireless `wlP9s9`. `sudo nmcli radio wifi off` would cut the
cluster off.

**Firmware capsules need `udisks2` unmasked.** The `ansible-sparks` play masks it (correctly, for
a serving host); stage capsules with `sudo systemctl unmask udisks2`, `fwupdmgr update`, then
re-mask before the flashing reboot.

## 2. Host baseline: 64 KiB kernel, swap, memory saver, fan control

Target state: upstream's qualified host (`upstream/config/kernel-trial.json`) — kernel
`7.0.0-1019-nvidia-64k` (five packages @ `7.0.0-1019.19~24.04.2`), driver `580.178.04`,
`kho=off` on the command line (`nvidia-spark-grub-kho`, shipped by DGX OS 26.09.2), the
16 GiB `/swap-64k.img` + memory policy, and the signed memory saver. Fan control is EC-refused on
this firmware and stays off (`host.fan_control=false`). One node at a time, workers first; the
retained 4 KiB kernel `7.0.0-1019-nvidia` stays installed as the rollback on every node.

With **Secure Boot on**, the two DKMS modules are signed; one MOK enrollment per node is needed at
a firmware console (stage with `mokutil --import`, reboot, **Enroll MOK → Continue → Yes →
password → Reboot**). The migration completed this on all four nodes on 2026-12-11/12: the saver
is installed and loaded (packing `Y`). Fan control is the exception: EC `0x03000d07` refuses the
floor-write path, so `install-fan-control` is expected to be refused and `host.fan_control` stays
`false` — it is not a pending enrollment.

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
# 3) memory saver (MOK enrolled); fan control only for staging/re-test on this EC:
sudo scripts/install-fan-control                       # EC 0x03000d07 refuses floor writes; expected refusal
sudo scripts/install-memory-saver                      # MOK enrolled; expect packing Y
cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables   # Y
```

Gate values (upstream `docs/setup.md` §2 check): `getconf PAGESIZE` → `65536`, packing `Y`,
`/swap-64k.img` active, `spark-ds41f-kernel-memory.service` active, `kho=off` on
`/proc/cmdline`. Rollback: boot the retained `7.0.0-1019-nvidia` entry (GRUB pin file
`/etc/default/grub.d/zz-spark-kernel-trial.cfg`), serve `tp4-ring-4k`. The first 64 KiB boot
rewrote `/swap.img` with a 64 KiB header, so a fallback boot has **no active swap** until
`sudo swapoff /swap.img` (if active), `sudo mkswap /swap.img`, then
`sudo systemctl start spark-ds41f-kernel-memory.service` — `mkswap` on an active swapfile fails
silently. Then stock UVM loads (upstream `docs/setup.md` §"Revert the 64 KiB kernel").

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

At this pin the model is `DeepSeek-V4.1-Flash-1214` (`8108c1f477ea…`), ~510 GB, in the HF cache
snapshot `models--deepseek-ai--DeepSeek-V4.1-Flash-1214/snapshots/8108c1f4…` mounted read-only
at `/hub`; there is **no weight modification and no materialization step** in this lane (unlike
the SGLang lane's hardlink tree). Download it once per node — the launcher checks free space
first, and the pinned revision matters (HF `main` is `1589ebaa…`, a README-only difference):

```bash
cd upstream
python3 bin/spark doctor --download              # hf download at the pinned revision, per node
ls ~/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1214/snapshots/8108c1f4*/ | wc -l
```

Because 1017 and 1214 share Engram shapes, the packed tables from the old checkpoint are
silently reusable by name+size. 1214 fingerprints them and repacks on its own; still clear the
host directory before the first 1214 boot on each node:

```bash
# from the recipe directory (the host side of the container's /cache mount)
rm -f upstream/cache/spark-ds41f/engram-264-v1/*.packed
```

## 5. Image — on the head, with the lane down

```bash
cd upstream
python3 bin/spark build prepare                  # fetches the pinned sources, applies 44+21+4+5 patches
python3 bin/spark build check                    # verifies patch heads/trees
free -g | sed -n 2p                             # need >= 64 GiB MemAvailable
python3 bin/spark --cluster-config config/cluster.json build image --apply
python3 bin/spark --cluster-config config/cluster.json build distribute --apply
```

Needs no `spark-ds41f`/`^dsv41-` container running and ≥64 GiB free memory. The 1221 build also
pulls its base image (`docker.io/vllm/vllm-openai@sha256:3b2e7471…`, CUDA 13.5.37) and compiles
the `packages/spark_ds41` wheel in-image, so give it network and time. Distribution
streams the image over the management link (~30 GB ≈ 6 min/node) and re-checks content
identity per node. The result must carry **five** tree labels equal to
`releases/spark-ds41f-1221/cluster.json`'s `expected_labels` (see `site/lane.env`
`EXPECTED_LABELS`; `tile_kernels` retired at 1214).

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
| `cluster start` refuses "no release benchmark qualifies this shape" | expected only for the `tp4-ring-4k` rollback (`--unqualified-shape` via `site/lane.env` `SHAPE_UNQUALIFIED=1`); `tp4-ring` is upstream-qualified and needs no flag — seeing this while serving `tp4-ring` means the shape flip did not take |
| a routed PF has 0 or 2 IPv4 RoCE v2 GIDs | `site/gate-gid-slot.sh` names it; fix the netplan, never tune around it |
| `cluster sync` says "the deployed commit does not carry it" | the `profile_committed()` patch was lost — see `upstream/VENDORED-AT.md` |
| `doctor`: "tracked secret-like path" | the node map was renamed to `*.local.json`; keep `config/nodes-ring4.json` |
| `build prepare`: missing patch | the closure was hand-edited; regenerate it |
| image build refuses | ≥64 GiB free memory and no `spark-ds41f` container |
| `Permission denied` running `bin/spark` or `scripts/memguard*.sh` on a node | the vendor pass committed the tree `100644`; upstream pins the executed paths `100755` (the 1221 tree carries all 130 of them). Restore modes with `git update-index --chmod +x`, push, pull — see `upstream/VENDORED-AT.md` step 4. Do not chmod on the node |
| first 1221 boot prints wrong answers / repeated Engram repacks | the host `upstream/cache/spark-ds41f/engram-264-v1/` still holds 1017's packs; 1221 fingerprints and prunes them by default (a healthy boot reports `reused=True`), but clearing them first is the explicit switch (`rm -f …/*.packed`) |
| `rw mount source is unavailable: …/upstream/cache` | `{checkout}/cache` must exist on every node before the first start; `cluster sync` creates it at 1209, older pins need the `mkdir` above |
| `cluster start` refuses: "the nodes run different kernels" | new at 1209: every rank must report the same `uname -r` and page size; boot them all into `7.0.0-1019-nvidia-64k` (the retained `7.0.0-1019-nvidia` is only for a deliberate `tp4-ring-4k` rollback) |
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
  (its own 1221 tp4-ring suites — `2026-12-21-spark-ds41f-1221-tp4`). The `tp4-ring-4k` rollback
  remains unqualified (`--unqualified-shape`) until this site promotes a bench run.