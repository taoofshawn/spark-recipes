# MOK enrollment + fan control + memory saver — one KVM at a time

## Why this is needed (context)

Two out-of-tree kernel modules must load on each node: the **memory saver**
(`dgx-spark-memory-saver` 0.4.1 — a patched, signed `nvidia-uvm` that recovers ~1.8 GiB/node and
is what upstream qualifies `tp4-ring` on) and **fan control** (0.1.5). Secure Boot is ON with
only Canonical's CA in the firmware db, so the kernel refuses any module whose signing key is
not in the node's **MOK list**. The key pair is generated on every node and the builds are
already signed with it (`/etc/dkms/framework.conf` names it); the public half now sits staged in
NVRAM (`mokutil --import`). What staging cannot do is the acceptance step: the firmware
demands a physically present operator press **Enroll MOK → Continue → Yes** at the next boot.
That console step is deliberate — a root attacker over SSH must not be able to silently trust
its own module signatures in firmware. It is per-node (each machine has its own NVRAM db),
hence four screens. We already watched the mechanism from the other side: the unattended
parking reboots silently discarded every staged request because nobody accepted the screen.

**What it buys:** without the saver, the lane is parked forever on the 4 KiB fallback shape
(`tp4-ring-4k`, 10.5 GiB KV / 16 seqs, always `--unqualified-shape`); with it, upstream's
qualified `tp4-ring` (16.5 GiB / 32 seqs) becomes servable. Fan control is not serve-critical,
but bench numbers without it are measured on NVIDIA's fan curve and are not comparable with
references that ran the performance curve.

**Is disabling Secure Boot the easier path?** Physically yes — with SB off the modules load
unsigned and no firmware screen is ever needed again for module work. But it costs the same
console walk (flipping SB state is itself a per-node firmware visit), drops boot-chain integrity
permanently (tampered kernel/module injection becomes undetectable), diverges from
upstream's tested baseline (their receipts list Secure Boot ON), and `doctor --live` errors when
nodes disagree on Secure Boot state, so it is an all-four-or-none decision. **Recommendation:
enroll once per node during this walk.** After the enrollment, DKMS on every node signs future
builds with the same already-trusted key (saver rebuilds for new kernels, fan-control
upgrades, any new out-of-tree module you sign with this key) — no console for module work
ever again. Console becomes necessary only for a node reimage (fresh NVRAM), deliberate MOK
db edits, or boot-level failures.

---

Run-local MOK password: `Ds41f-64k-MOK-20261211`

Owner-run. One node per KVM session. The lane must be DOWN before the first KVM walk
(the memory saver refuses to install beside a serving container, and the GRUB repoint needs a
reboot anyway).

Run-local MOK password: `Ds41f-64k-MOK-20261211`
Node order: **spark-6d24 → spark-6d90 → spark-6d14 → spark-0f0b** (workers first, head last).

---

## 0. Stop the lane (SSH, once, before the first KVM walk)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh
# verify
for n in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh "$n.shawndo.intra" 'docker ps -a --format "{{.Names}}" | grep -c spark-ds41f'
done        # expect 0 on every line
```

---

## 1. Pre-flight per node (SSH, from the workstation — no KVM needed for this)

**GRUB pins were already repointed to the 64k entry on all four** (2026-12-11, when the fleet was
brought down for this window) — the step below is a verification only. Staging is also live on
all four (`--list-new` = 1). If a node reads 0 (an unattended boot discards the request), re-stage
with the one-liner.

```bash
# confirm the signing key is staged for the next boot
ssh spark-6d24.shawndo.intra 'sudo mokutil --list-new'
#   → should print ONE key (the dgx-spark-fan-control CA).
#   → if it prints nothing instead, re-stage:
#     ssh spark-6d24.shawndo.intra \
#       "printf '%s\n%s\n' 'Ds41f-64k-MOK-20261211' 'Ds41f-64k-MOK-20261211' \
#        | sudo mokutil --import /root/.local/share/dgx-spark-fan-control/keys/MOK.der"
#     then re-check with --list-new.

# repoint GRUB's default to the 64 KiB entry (so the enrollment reboot boots straight into 64k)
ssh spark-6d24.shawndo.intra 'uuid=$(findmnt -n -o UUID /); \
  echo "GRUB_DEFAULT=\"gnulinux-advanced-$uuid>gnulinux-7.0.0-1019-nvidia-64k-advanced-$uuid\"" \
  | sudo tee /etc/default/grub.d/zz-spark-kernel-trial.cfg; sudo update-grub'

# reboot; the MokManager screen appears on this boot
ssh spark-6d24.shawndo.intra 'sudo reboot'
```

---

## 2. At the KVM (the part you must do by hand)

1. Connect the KVM, watch the boot.
2. A **blue MokManager screen** appears. It does NOT wait forever (~10 s) — press keys promptly.
3. Press, in order:
   **Enroll MOK** → **Continue** → **Yes** → type the password
   `Ds41f-64k-MOK-20261211` → **Reboot**
4. The node boots normally afterward. Nothing else to press.
5. Walk the KVM to the next node and repeat from §1 (the §1 SSH steps for the *next* node can
   be done from the workstation while the current one is still rebooting — the KVM only needs to
   be in front of the node long enough for step 3).

If you miss the screen on a node: it times out, the boot continues normally, the pending request
is discarded, and no damage is done. Just re-run §1's re-stage + `update-grub` for that node and
reboot again.

---

## 3. After each enrollment (SSH)

```bash
ssh spark-6d24.shawndo.intra '
# enrollment took?
sudo mokutil --list-enrolled | grep -c "dgx-spark-fan-control\|CN="        # expect >= 2

# booted the 64k kernel and the driver is healthy?
uname -r                                # 7.0.0-1019-nvidia-64k
getconf PAGESIZE                        # 65536
grep -o kho=off /proc/cmdline           # kho=off
nvidia-smi --query-gpu=driver_version,clocks.sm --format=csv,noheader  # 580.178.04 / ~2400 idle

# fan control now completes (key is enrolled)
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
sudo ./scripts/install-fan-control      # expect "Installed." and no refusal
sudo systemctl enable --now dgx-fan-control.service
systemctl status dgx-fan-control.service --no-pager | head -5

# memory saver install
sudo ./scripts/install-memory-saver
sudo dkms status -m dgx-spark-memory-saver                 # 0.4.1 / 7.0.0-1019-nvidia-64k
cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables   # Y

# CUDA validation on the running node
docker run --rm --gpus all --entrypoint python3 spark-ds41f:1209-o5 \
  -c "import torch; print(torch.cuda.is_available())"      # True
'
```

If `uvm_pack_sysmem_leaf_tables` is not `Y` after the saver install, the stock UVM is still
loaded — reboot once and re-check.

---

## 4. After all four nodes: flip the shape to `tp4-ring`

On the workstation:

```bash
cd deepseek-v41-flash-christopherowen
# regenerate cluster.json + site.json onto upstream's qualified shape
RECIPE_DEPLOY_BRANCH=dev python3 ../dev-tools/vendor/appliers/site-values.py upstream/config/cluster.json
# expect: no RECIPE_SHAPE → default tp4-ring; site.json {"shape": "tp4-ring"}

# edit site/lane.env:  SHAPE="tp4-ring"  and  SHAPE_UNQUALIFIED=0
git add site/lane.env upstream/config/cluster.json upstream/config/site.json
git commit -m "dsv41: shape flips to upstream's qualified tp4-ring (MOK enrolled, saver installed)"
git push origin dev
for n in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh "$n.shawndo.intra" 'cd ~/code/spark-recipes && git pull --ff-only -q origin dev'
done

# restart + bench
./bin/start.sh
# the model-name-proxy does not auto-start after the head's reboot:
ssh spark-0f0b.shawndo.intra 'cd ~/code/spark-recipes/model-name-proxy && docker compose --env-file .env up -d'
ssh spark-0f0b.shawndo.intra 'curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:4000/v1/models'   # 200, model spark-llm
ssh spark-0f0b.shawndo.intra 'cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream && \
  bin/spark --cluster-config config/cluster.json doctor --live'                 # expect no kernel/saver findings
ssh spark-0f0b.shawndo.intra 'cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream && \
  bin/spark --cluster-config config/cluster.json bench'
```

`bin/start.sh --dry-run` should print **`site agrees: shape tp4-ring … `** (no
`--unqualified-shape` in the rendered launch after the lane.env change).

---

## Gotchas

- The MokManager screen waits ~10 s. Miss it and the request is discarded — re-stage and reboot.
- Boot order matters: repoint GRUB **before** the enrollment reboot so the node boots straight
  into 64 KiB; that is the same reboot, so you only stand at the console once per node.
- `install-memory-saver` refuses if `/swap-64k.img` is not configured — Phase D already wrote it,
  so it should be present; if not, `sudo scripts/configure-swap` first.
- On 6d90 the CX7 firmware is a revision behind (28.45.4028 vs 28.50.1002) — out of scope; the
  preflight treats this as a WARN.
- After the flip-back, `deployment.branch` returns to `main` in a two-line commit **before** the
  promotion (`promote-to-prod.sh` refuses a tree that still says `dev`).
