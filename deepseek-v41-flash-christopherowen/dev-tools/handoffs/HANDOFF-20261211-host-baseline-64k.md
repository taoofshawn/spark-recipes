# Host baseline → upstream-qualified (64 KiB + memory saver) — autonomous work order

**Mission:** move all four DGX Sparks from the site's 6.17 / 4 KiB-page host baseline onto the
configuration upstream qualifies `tp4-ring` on — `7.0.0-1019-nvidia-64k`, `kho=off`, driver
`580.178.04`, the memory saver, the 64 KiB swap/memory policy, fan control — then serve `tp4-ring`
with no site shape override, measure it, and land the repo change on `dev`.

**Executed by:** a remote agent on the owner's workstation (`C:\Users\sdrew\code\github.com\taoofshawn\spark-recipes`),
which reaches the nodes over SSH. The agent does **not** run on the Sparks and must assume any node
can reboot or be offline at any moment.

**Owner's decisions (settled 2026-12-11):**

| id | decision |
|---|---|
| D1 | **Take the firmware/OS OTA first.** Target: all four nodes uniform on DGX OS **`26.09.2`** — the release upstream documents as its baseline ("26.09.2 or later", `docs/setup.md:56`). Two nodes are already there; the other two are on `26.04.1` and must be brought **up to `26.09.2`, not to the `26.09.3` candidate** (see the kernel `1025` hazard in §2). If `26.09.2` is no longer installable, take `26.09.3` and record the deviation — do not leave the four nodes on different OTA versions. |
| D2 | **Install fan control** (`0.1.5`), and let the memory saver sign with its key. |
| D3 | **Keep** the `tp4-ring-4k` rollback shape for now; **record an open item** to delete it once 64 KiB is validated (Follow-up F1). |
| D4 | **Retire** `--unqualified-shape`. |
| D5 | Taking the containers down is authorised. |
| D6 | **No pre-flight "is the cluster clear" check** — when the go signal is given, assume the lane may be torn down. |
| D7 | **Upstream verbatim**: do not carry the site's `copy_drafts_max_drafts=30` mitigation onto `tp4-ring`. The goal is to minimise deltas from upstream. |

**Non-goal:** minimising downtime, or preserving the current 4 KiB serving shape beyond its role as
a rollback. Minimising modification from upstream is the objective (D7).

---

## 1. Agent operating contract

**You are autonomous.** Complete the run, troubleshoot from this document and the vendored
upstream docs, and return with the result. Do not ask for permission for any step below — the owner
has authorised the whole run, including container teardown and node reboots.

**Stop and report only for the escalations in §5 and §7.** Everything else is yours to decide.

**Evidence discipline** (this is how the run stays auditable):
- Every phase ends with a verification block. Record its **actual output**, not "passed".
- Maintain the ledger in §6 as a file in the repo, committed as you go:
  `deepseek-v41-flash-christopherowen/dev-tools/handoffs/RUN-20261211-host-baseline-64k.state.md`.
  A fresh agent must be able to resume from it alone.
- Never claim a step succeeded without the command output that proves it.

**Hard rules** (from `AGENTS.md`; violating these breaks the repo, not just the run):
- Recipe changes flow repo → nodes. **Never** `sed -i`, `scp`, heredoc or hand-edit a file on a
  node. Nodes get changes by `git pull` of the deployed branch.
- `upstream/config/cluster.json` and `config/site.json` are **generated** by
  `dev-tools/vendor/appliers/site-values.py`. Never hand-edit them.
- The fabric is out of scope. `CONTRACT_DIGEST` must still read
  `ebb9733317a47032e5e17fe37ba7dfcb3c30f006333bbda3eb27a5ba3103f323` at the end.
- One lane at a time. `bin/guard.sh` is fail-closed; do not bypass it.
- Don't rename the node map to `*.local.json` (`doctor` → "tracked secret-like path").
- The vendored tree is `* -text`; never rewrite it with CRLF.

**Where to run what:**

| runs on | commands |
|---|---|
| workstation | repo edits, `git`, `promote-to-prod.sh`, `site/fabric/preflight.sh`, `ssh` |
| **a node** | `upstream/bin/spark …` (`doctor`, `cluster`, `build`, `bench`), upstream `scripts/*` |
| console (human) | only §5's two items |

The `bin/spark` CLI is Linux-only (`fcntl`): a dry run on the workstation fails with an `fcntl`
import error. Run every `bin/spark`/`bin/start.sh` verification **on a node**.

---

## 2. Established facts (probed 2026-12-11, read-only)

| fact | head `spark-0f0b` | `spark-6d14` | `spark-6d90` | `spark-6d24` |
|---|---|---|---|---|
| `uname -r` | `6.17.0-1032-nvidia` | same | same | same |
| `getconf PAGESIZE` | `4096` | `4096` | `4096` | `4096` |
| Secure Boot | **enabled** | enabled | enabled | enabled |
| enrolled MOK | **Canonical CA only** | same | same | same |
| `dkms` installed | **no** | no | no | no |
| `nvidia-spark-grub-kho` | **not installed** | not installed | **1.0-1** | **1.0-1** |
| `dgx-spark-ota-update-meta` installed | `26.04.1` | `26.04.1` | `26.09.2` | `26.09.2` |
| same, candidate | `26.09.3` | `26.09.3` | `26.09.3` | `26.09.3` |
| `linux-image-7.0.0-1019-nvidia-64k` candidate | `7.0.0-1019.19~24.04.2` | same | same | same |
| `/etc/dgx-release` | `SWBUILD 7.2.3`, 2025-09-10 | — | — | — |

Reproduce with:

```bash
for n in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh "$n.shawndo.intra" 'echo "=== $HOSTNAME"; uname -r; getconf PAGESIZE; mokutil --sb-state;
    sudo -n mokutil --list-enrolled | grep -E "Subject:" | head; command -v dkms || echo "no dkms";
    dpkg -s nvidia-spark-grub-kho 2>/dev/null | grep -E "^(Status|Version)";
    apt-cache policy dgx-spark-ota-update-meta linux-image-7.0.0-1019-nvidia-64k | grep -E "Candidate|Installed"'
done
```

**Consequences you must design around:**
1. **The nodes are not uniform.** Two already have `nvidia-spark-grub-kho` and OTA `26.09.2`; two are
   on `26.04.1` without it. Phase A makes them uniform **before** anything else.
2. **Secure Boot is on with no key of ours enrolled.** Both DKMS modules (fan control, memory
   saver) will build but **not load** until a key is enrolled at a firmware screen. That is the
   one unavoidable human step — see §5.1.
3. **The pinned 64 KiB kernel version is available, exactly as pinned** (`7.0.0-1019.19~24.04.2`).
   No version drift to negotiate in Phase C.
4. `dkms` is absent, so the first script that needs it must install it (upstream's
   `scripts/install-fan-control` and `scripts/install-memory-saver` handle their own prerequisites;
   if either reports `dkms: not found`, `sudo apt-get install -y dkms` and re-run).
5. **Kernel `7.0.0-1025` is a hazard.** The 26.09.3 OTA may make it the GRUB default. It has open
   memory-corruption/freeze reports (NVIDIA forum 388215, active 2026-12-10). After any OTA reboot,
   if `uname -r` is `7.0.0-1025-nvidia`, do **not** serve: pin GRUB to the 64 KiB `1019` entry
   (Phase C) and reboot before continuing.

---

## 3. Target state (verbatim from the pinned upstream tree)

**Host** — `upstream/config/kernel-trial.json`:

| item | value |
|---|---|
| kernel | `7.0.0-1019-nvidia-64k` |
| packages (5) | `linux-{image,modules,headers,tools}-7.0.0-1019-nvidia-64k` and `linux-modules-nvidia-580-open-7.0.0-1019-nvidia-64k`, all `7.0.0-1019.19~24.04.2` |
| retained fallback | `7.0.0-1019-nvidia` (4 KiB) — installed, never default |
| driver | `580.178.04` |
| memory saver | `dgx-spark-memory-saver` DKMS `0.4.1` @ `ec1b17a8ac713c6357b8f22983ded8503a524849` |
| boot parameter | `kho=off` (`grep -o kho=off /proc/cmdline`) |
| swap | 16 GiB `/swap-64k.img`, 64 KiB header; `/swap.img` `noauto` |
| memory policy | `spark-ds41f-kernel-memory.service` active; THP `never`; `vm.min_free_kbytes=45166` |
| gate values | `getconf PAGESIZE` → `65536`; `uvm_pack_sysmem_leaf_tables` → `Y` |
| OS | DGX Spark `26.09.2` (upstream baseline) — uniform across all four |
| fan control | `0.1.5`, DKMS module + `dgx-fan-control.service`; `host.fan_control` → `true` when installed |

**Shape** — `upstream/config/cluster.json` `shapes.tp4-ring`:

| field | value |
|---|---|
| context | `1,048,576` |
| `max_num_seqs` | `32` |
| `max_num_batched_tokens` | `16,384` |
| `kv_cache_memory_bytes` | `17716740096` (16.5 GiB) |
| qualified reference | `manifests/suites/2026-12-09-spark-ds41f-1209-tp4` |

**Read too:** `upstream/docs/setup.md` §2, `upstream/docs/recovery.md` §"Kernel" and §"GB10 GPU
clock latch", `upstream/docs/memory-profiles.md`, `upstream/docs/doctor.md` §"Kernel and memory
saver". They are the authority; this document is the run order.

---

## 4. Run order at a glance

| phase | what | on | human? |
|---|---|---|---|
| **A** | make the four nodes uniform at DGX OS 26.09.2 (OTA metadata + firmware) | node | no |
| **B** | remove the latch cause: `configure-time-sync` on all four | node | no |
| **C** | 64 KiB kernel + GRUB pin + `kho=off` + driver, one node at a time | node | no |
| **D** | swap + memory policy | node | no |
| **E** | fan control install, `host.fan_control=true`, repo change | node + repo | **§5.1** |
| **F** | memory saver install | node | **§5.1** |
| **G** | repo prep (shape, pins, preflight, aligners, docs) — **after F**, see §4 note | workstation | no |
| **H** | all-four gate, fabric re-verify, serve `tp4-ring`, bench, record, promote | mixed | no |

G has no host preconditions, but run it **after F, not before**: it flips `site/lane.env` to the
64 KiB shape, and the launcher would refuse that shape until the hosts are migrated. Repo and hosts
then become consistent in one step.

---

## 5. The only human steps

### 5.1 Secure Boot: enrol a signing key on each node (one firmware screen per node)

Secure Boot is enabled and only Canonical's CA is enrolled, so a DKMS module you build will not
load. There is no way to complete this from SSH.

**Do this:**
1. On each node, install fan control *without* enrolling (it will create the key and print the
   command), then import the key non-interactively:
   ```bash
   ssh <node> 'cd <checkout>/upstream && sudo scripts/install-fan-control' || true
   ssh <node> 'sudo mokutil --list-new; ls -1 /root/.local/share/dgx-spark-fan-control/keys/'
   ssh <node> 'printf "%s\n%s\n" "$MOKPW" "$MOKPW" | sudo mokutil --import /root/.local/share/dgx-spark-fan-control/keys/MOK.der'
   ```
   Use a run-local password you record in the ledger. `mokutil --import` only *stages* the key;
   `mokutil --list-new` must show it.
2. When all four are staged, **ask the owner for one console window** (this is the escalation) and
   report exactly: which nodes, and that MokManager must "Enroll MOK → Continue → Yes" on the next
   boot of each. Then reboot all four and wait.
3. Verify before continuing:
   ```bash
   for n in …; do ssh $n 'sudo mokutil --list-enrolled | grep -c "dgx-spark-fan-control\|CN="'; done
   ssh <node> 'cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables'
   ssh <node> 'sudo dkms status'
   ```
   A node whose key is not enrolled is not ready; loop the escalation for just that node.

**If the owner instead disables Secure Boot** (`mokutil --sb-state` → disabled after a firmware
change), skip 1–2 entirely and verify `dkms status` reports the modules loaded.

**Ordering that keeps the lane useful meanwhile:** E and F are last. If §5.1 is blocked, complete
A–D + G and serve the retained 4 KiB fallback on `tp4-ring-4k` — do not leave the cluster with no
working shape because a key is pending.

### 5.2 AC power cycle — conditional, only if a node latches

A GB10 can latch at ~500–720 MHz after a firmware update (`recovery.md` §"GB10 GPU clock latch").
Neither a warm reboot nor `nvidia-smi -lgc` clears it; **removing AC for ≥1 minute does**. Phase B
removes the documented cause (the EC hardware-clock write) before the OTA, which is why this is
conditional rather than routine.

Detect after every OTA reboot:
```bash
ssh <node> 'nvidia-smi --query-gpu=clocks.sm,power.draw --format=csv; \
  systemctl status dgx-fan-control 2>/dev/null | head -3'
```
Under load a healthy node boosts to ~2400 MHz. A reading stuck at ~500–600 MHz and ~10–12 W with no
driver error means latched: **stop work on that node and escalate** — it needs hands on the power.

---

## 6. Ledger (maintain this in the repo, commit as you go)

Create `dev-tools/handoffs/RUN-20261211-host-baseline-64k.state.md` and keep this table current:

```markdown
| node | OTA | kho pkg | kernel | PAGESIZE | driver | swap-64k | saver | fan | MOK staged | MOK enrolled | notes |
|---|---|---|---|---|---|---|---|---|---|---|---|
| spark-0f0b (rank0, head) | | | | | | | | | | | |
| spark-6d14 (rank1) | | | | | | | | | | | |
| spark-6d90 (rank2) | | | | | | | | | | | |
| spark-6d24 (rank3) | | | | | | | | | | | |
```

Also record: BIOS/EC/SoC/PD versions per node, the run-local MOK password, every deviation from this
document and why, and the exact commit SHAs used.

---

## Phase A — Uniform DGX OS 26.09.2 (nodes, no human)

Do one node at a time, **workers first** (`spark-6d24` → `spark-6d90` → `spark-6d14`), head
(`spark-0f0b`) last.

- [ ] **A1. Stop the lane.** From the workstation:
  ```bash
  cd deepseek-v41-flash-christopherowen && ./bin/stop.sh
  for n in 4 3 2 1 0; do ssh spark-... 'docker ps -a --format "{{.Names}}" | grep -c spark-ds41f'; done
  ```
  Expected: `0` everywhere. D5/D6 authorise this; do not wait for further confirmation.
- [ ] **A2. Record the before-state** per node (kernel, page size, driver, `free -g`, the boot
  log's `Memory:` line, BIOS/EC versions via `sudo dmidecode -s bios-version` and
  `sudo fwupdmgr get-devices`). Put it in the ledger.
- [ ] **A3. Upgrade the OS metadata on one node**, pinning upstream's baseline release:
  ```bash
  ssh <node> 'apt-cache policy dgx-spark-ota-update-meta | head -6'
  ssh <node> 'sudo apt-get update && sudo DEBIAN_FRONTEND=noninteractive apt-get -y \
      install dgx-spark-ota-update-meta=26.09.2 || \
    sudo DEBIAN_FRONTEND=noninteractive apt-get -y install dgx-spark-ota-update-meta'
  ssh <node> 'sudo DEBIAN_FRONTEND=noninteractive apt-get -y full-upgrade'
  ssh <node> 'dpkg -s dgx-spark-ota-update-meta | grep Version; dpkg -s nvidia-spark-grub-kho | grep -E "^(Status|Version)"'
  ```
  Expected: `26.09.2` (or `26.09.3` if `26.09.2` is unavailable — **record the deviation and why**),
  and `nvidia-spark-grub-kho 1.0-1` installed.
  If `full-upgrade` proposes removing packages you did not expect, capture the plan and proceed only
  if it removes nothing outside `linux-*7.0.0-1025*` / `linux-*6.17*`; record it either way.
- [ ] **A3b. Pin the OTA meta so the fleet cannot drift apart later:**
  ```bash
  ssh <node> 'sudo apt-mark hold dgx-spark-ota-update-meta && apt-mark showhold | grep ota'
  ```
- [ ] **A4. Firmware capsules:**
  ```bash
  ssh <node> 'sudo fwupdmgr refresh --force && sudo fwupdmgr get-updates && sudo fwupdmgr update -y'
  ```
  Rules: a capsule flashes **during the following boot**; never interrupt power. If `fwupdmgr`
  reboots the node, wait for it to come back:
  ```bash
  until ssh -o ConnectTimeout=5 -o BatchMode=yes <node> true 2>/dev/null; do sleep 20; done
  ```
  Timeout 20 minutes, then escalate.
- [ ] **A5. Check the booted kernel before anything else:**
  ```bash
  ssh <node> 'uname -r; grep -o kho=off /proc/cmdline; getconf PAGESIZE'
  ```
  - `7.0.0-1025-nvidia` → **do not proceed with this node's boot**; go straight to Phase C, which
    pins the `1019` 64 KiB entry, then reboot.
  - `6.17.0-1032-nvidia` → normal; the OTA did not change the boot kernel on this node. Continue.
  - `kho=off` should be present on nodes where `nvidia-spark-grub-kho` is installed now; if absent,
    `sudo update-grub` and reboot, then re-check.
- [ ] **A6. Clock/latch check** (§5.2 detection command). Healthy or escalate.
- [ ] **A7. UEFI boot order** — a firmware update can leave a network/PXE entry first (~1 min of
  DHCP per boot):
  ```bash
  ssh <node> 'sudo efibootmgr | head -8'
  ```
  If a PXE/network entry precedes the OS: `sudo efibootmgr --bootorder <os-ids-first>` and record it.
- [ ] **A8.** Repeat A2–A7 for the other three nodes. **Do not leave Phase A until
  `apt-cache policy dgx-spark-ota-update-meta` reports the same `Installed:` version on all four (26.09.2 unless the deviation was recorded).**

**Failure modes:** `dpkg` lock held → wait and retry. `fwupdmgr` no devices → `sudo systemctl start
fwupd` first. Node does not come back → poll 20 minutes, then escalate. Partial OTA (meta updated, kho missing) →
re-run A3 until both are present.

---

## Phase B — Remove the latch cause (nodes, no human, no reboot)

Run on **all four**, before any further reboots. `recovery.md` §"Cause and prevention": the kernel's
`CONFIG_RTC_SYSTOHC` hardware-clock write can collide with EC fan/thermal traffic on one mailbox and
freeze the EC, which latches the GPU at ~500 MHz. chrony without `rtcsync` stops the write.

- [ ] **B1.**
  ```bash
  ssh <node> 'cd <checkout>/upstream && sudo scripts/configure-time-sync'
  ```
- [ ] **B2. Verify:**
  ```bash
  ssh <node> 'systemctl is-active chrony; timedatectl | head -3; cat /sys/module/rtc_efi/parameters/* 2>/dev/null; \
    sudo cat /etc/chrony/chrony.conf | grep -E "^(rtcsync|#rtcsync)"'
  ```
  Expected: chrony active, `rtcsync` commented out or absent. A node still running
  `systemd-timesyncd` is not done.

---

## Phase C — 64 KiB kernel, GRUB pin, `kho=off`, driver (nodes, one at a time)

- [ ] **C1. Install the pinned kernel** (the repo wrapper in G5 calls upstream's installer; until G5
  lands, invoke upstream directly — it is the same logic):
  ```bash
  ssh <node> 'cd <checkout>/upstream && sudo scripts/install-64k-kernel'
  ssh <node> 'dpkg -l | grep -E "7\.0\.0-1019-nvidia-64k" ; grep -o "gnulinux-7.0.0-1019-nvidia-64k" /etc/default/grub.d/zz-spark-kernel-trial.cfg'
  ```
  Expected: five packages at `7.0.0-1019.19~24.04.2`; GRUB default pinned to the 64 KiB entry.
  If `apt` cannot satisfy an exact version, install the same package names unpinned, confirm the
  version equals the pin, and record the deviation.
- [ ] **C2. Keep `kho=off` explicit.** `nvidia-spark-grub-kho` supplies it for *all* kernels on the
  node. Confirm after the reboot, not before.
- [ ] **C3. Keep the 4 KiB fallback installed:**
  ```bash
  ssh <node> 'dpkg -s linux-image-7.0.0-1019-nvidia >/dev/null && echo "fallback present" || sudo apt-get install -y linux-image-7.0.0-1019-nvidia'
  ```
- [ ] **C4. Reboot and verify all four gate values:**
  ```bash
  ssh <node> 'sudo reboot'
  until ssh -o ConnectTimeout=5 -o BatchMode=yes <node> true 2>/dev/null; do sleep 15; done
  ssh <node> 'uname -r; getconf PAGESIZE; grep -o kho=off /proc/cmdline; nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1'
  ```
  Expected: `7.0.0-1019-nvidia-64k`, `65536`, `kho=off`, `580.178.04`.
- [ ] **C5. Align the driver if needed** (target `580.178.04`; the 64 KiB `linux-modules-nvidia-580-open…`
  package is the module half):
  ```bash
  ssh <node> 'sudo apt-get install -y nvidia-driver-580-open=580.178.04-0ubuntu0.24.04.1 || sudo apt-get install -y nvidia-driver-580-open'
  ssh <node> 'nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1'
  ```
  If `580.178.04` is not installable after the OTA, **escalate** — do not serve on a different
  driver; the memory saver is built against the pinned one.
- [ ] **C6. Hold the set:**
  ```bash
  ssh <node> 'sudo apt-mark hold linux-image-7.0.0-1019-nvidia-64k linux-modules-7.0.0-1019-nvidia-64k \
    linux-modules-nvidia-580-open-7.0.0-1019-nvidia-64k linux-headers-7.0.0-1019-nvidia-64k \
    linux-tools-7.0.0-1019-nvidia-64k linux-image-7.0.0-1019-nvidia && apt-mark showhold'
  ```
- [ ] **C7.** Repeat C1–C6 for the other three nodes. **Do not leave Phase C until all four report
  the same `uname -r` and `getconf PAGESIZE`** — `cluster start` refuses mixed nodes.

---

## Phase D — swap and memory policy (nodes, no reboot)

- [ ] **D1.**
  ```bash
  ssh <node> 'cd <checkout>/upstream && sudo scripts/configure-swap'
  ```
- [ ] **D2. Verify:**
  ```bash
  ssh <node> 'swapon --show; systemctl is-active spark-ds41f-kernel-memory.service; \
    cat /sys/kernel/mm/transparent_hugepage/enabled; sysctl -n vm.min_free_kbytes'
  ```
  Expected: `/swap-64k.img` active, service `active`, `[never]`, `45166` (45146–45166 accepted).
- [ ] **D3.** Repeat on all four.

---

## Phase E — fan control (nodes + repo; needs §5.1)

- [ ] **E1. Install on each node** (creates the MOK key; see §5.1 for the enrolment itself):
  ```bash
  ssh <node> 'cd <checkout>/upstream && sudo scripts/install-fan-control'
  ssh <node> 'sudo dkms status -m dgx-spark-fan-control; lsmod | grep dgx' 
  ```
- [ ] **E2. Install its service** and record the module version:
  ```bash
  ssh <node> 'sudo systemctl enable --now dgx-fan-control.service 2>/dev/null; systemctl status dgx-fan-control.service --no-pager | head -5'
  ```
  `doctor` expects module `0.1.5`. If the driver refuses the unit ("binds only where the firmware
  answers as the version it was validated on"), record it, set `fan_control` back to `false` for the
  run, and continue — it does not block serving (it does make bench numbers non-comparable; say so
  in the report).
- [ ] **E3. Flip the site switch only if the module loaded on all four:** in G1's applier the site
  `set{}`/`cluster.json` `host.fan_control` becomes `true`; commit and re-generate.
- [ ] **E4.** Complete §5.1 (MOK enrolment) before Phase F.

---

## Phase F — memory saver (nodes; needs §5.1)

- [ ] **F1.** Confirm the key is enrolled and `dkms` present (§5.1 step 3).
- [ ] **F2.**
  ```bash
  ssh <node> 'cd <checkout>/upstream && sudo scripts/install-memory-saver'
  ```
- [ ] **F3. Verify:**
  ```bash
  ssh <node> 'sudo dkms status -m dgx-spark-memory-saver; \
    cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables; \
    modinfo nvidia_uvm | grep -E "^(version|srcversion)"'
  ```
  Expected: `0.4.1` built for `7.0.0-1019-nvidia-64k`; `Y`. If the parameter is absent, the module
  is not loaded — reboot and re-check.
- [ ] **F4. CUDA validation per node, lane still down:**
  ```bash
  ssh <node> 'cd <checkout> && docker run --rm --gpus all <image> python3 -c "import torch;print(torch.cuda.is_available())"'
  ```
  Expected `True`. Do not launch the cluster until all four pass.
- [ ] **F5.** Repeat F2–F4 on all four.

---

## Phase G — repo prep (workstation; run after F)

**Precondition:** clean worktree on `dev`, `dev == origin/dev`.

### G1. The shape generator

**Files:** `dev-tools/vendor/appliers/site-values.py:33,75-111`

- [ ] **G1.1** Make the shape env-driven, default `tp4-ring`:
  ```python
  # Shape this site is cabled as: upstream's qualified four-node switchless ring shape.
  # The 4 KiB variant is retained as the rollback (owner, 2026-12-11) and re-pointed at the
  # retained fallback kernel, so a rollback needs no package change. Open item F1 removes it
  # once 64 KiB is validated and healthy.
  SITE_SHAPE = os.environ.get("RECIPE_SHAPE", "tp4-ring")
  ```
- [ ] **G1.2** Build the site block **only when it is site-specific**, and guard it — assigning into
  `d["shapes"]` unconditionally would overwrite the pin's own qualified shape:
  ```python
  if SITE_SHAPE != "tp4-ring":          # never overwrite the pin's own qualified shape
      d["shapes"][SITE_SHAPE] = {
          "extends": "tp4-ring",
          "nodes_config": "config/nodes-ring4.json",
          "host": {"kernel": {
              "release": "7.0.0-1019-nvidia",   # upstream's retained 4 KiB fallback
              "page_size": 4096,
              "memory_saver_required": False,
          }},
          "sizing": {
              "max_model_len": 1048576,
              "max_num_seqs": 16,
              "max_num_batched_tokens": 8192,
              "kv_cache_memory_bytes": 11274289152,
              "prefix_cache_retention_interval": 8192,
          },
          "notes": ("site-shawndo rollback: the 2026-10-17 four-node 4 KiB receipt's sizing on the "
                    "retained 7.0.0-1019-nvidia 4 KiB kernel without the memory saver. Unqualified: "
                    "no release benchmark covers it. 6.17.0-1032-nvidia retired 2026-12-11 "
                    "(KHO root cause; kho=off is upstream's fix)."),
      }
      if COPY_DRAFTS:
          d["shapes"][SITE_SHAPE]["speculative"] = {"copy_drafts_max_drafts": int(COPY_DRAFTS)}

  d["default_shape"] = SITE_SHAPE
  ```
  Per **D7** the run uses `tp4-ring`, so the `COPY_DRAFTS` mitigation is not applied to the served
  shape. Leave the switch in place for the rollback shape only.
- [ ] **G1.3** Regenerate twice and prove idempotence (`RECIPE_DEPLOY_BRANCH=dev` while the nodes run
  the validation window):
  ```bash
  cd deepseek-v41-flash-christopherowen/upstream
  RECIPE_DEPLOY_BRANCH=dev python3 ../../dev-tools/vendor/appliers/site-values.py config/cluster.json
  sha256sum config/cluster.json config/site.json
  RECIPE_DEPLOY_BRANCH=dev python3 ../../dev-tools/vendor/appliers/site-values.py config/cluster.json
  sha256sum config/cluster.json config/site.json
  ```
  Expected: identical digests; `config/site.json` reads `{"shape": "tp4-ring"}`.
- [ ] **G1.4** Assert the generated shape equals the pin's:
  ```bash
  python3 - <<'PY'
  import json
  d = json.load(open("config/cluster.json"))
  print("default_shape:", d["default_shape"])
  print("sizing:", d["shapes"]["tp4-ring"]["sizing"])
  print("rollback kernel:", d["shapes"]["tp4-ring-4k"]["host"]["kernel"])
  assert d["default_shape"] == "tp4-ring"
  assert d["shapes"]["tp4-ring-4k"]["host"]["kernel"]["release"] == "7.0.0-1019-nvidia"
  assert d["shapes"]["tp4-ring"]["sizing"]["kv_cache_memory_bytes"] == 17716740096
  PY
  ```
- [ ] **G1.5** Commit:
  ```bash
  git add dev-tools/vendor/appliers/site-values.py upstream/config/cluster.json upstream/config/site.json
  git commit -m "dsv41: site shape becomes upstream's qualified tp4-ring; 4 KiB block retained on the 7.0 fallback kernel"
  ```

### G2. Launcher constants

**Files:** `site/lane.env:32,47`

- [ ] **G2.1**
  ```
  SHAPE="tp4-ring"
  ...
  SHAPE_UNQUALIFIED=0                  # tp4-ring carries benchmark_reference (upstream 1209 suite)
  ```
- [ ] **G2.2** Verify the drift check **on a node** (the CLI needs Linux):
  ```bash
  ssh spark-0f0b 'cd <checkout>/deepseek-v41-flash-christopherowen && git pull --ff-only && ./bin/start.sh --dry-run 2>&1 | grep -E "site agrees|site drift"'
  ```
  Expected: `site agrees: shape tp4-ring, container spark-ds41f, image spark-ds41f:1209-o5, branch <b> @ <sha>`.
- [ ] **G2.3** Commit.

### G3. Host pins

**Files:** `site/fabric/scripts/node/bootstrap/versions.env` (live: `site/fabric/preflight.sh:53`
sources it; today it still describes the retired GLM-lane/6.17 pin)

- [ ] **G3.1** Replace the kernel/driver block:
  ```sh
  # Kernel the cluster is pinned to (uname -r must match exactly).
  # 64 KiB flavour: upstream qualifies every 1M-context shape on it (config/kernel-trial.json).
  KERNEL=7.0.0-1019-nvidia-64k
  # Retained 4 KiB fallback (must stay installed; GRUB keeps its entry).
  KERNEL_FALLBACK=7.0.0-1019-nvidia
  # Page size the pinned kernel must report.
  KERNEL_PAGE_SIZE=65536
  # The 7.0 kernel enables Kexec HandOver by default: its scratch pages break RDMA memory
  # registration and reserve ~7.2 GiB at boot. DGX OS 26.09.2+ supplies this parameter via
  # nvidia-spark-grub-kho; the gate fails when it is missing.
  KERNEL_REQUIRED_CMDLINE=kho=off

  KERNEL_PKGS="linux-image-7.0.0-1019-nvidia-64k linux-modules-7.0.0-1019-nvidia-64k linux-modules-nvidia-580-open-7.0.0-1019-nvidia-64k linux-headers-7.0.0-1019-nvidia-64k linux-tools-7.0.0-1019-nvidia-64k"
  KERNEL_PKGS_EXTRA=""
  DRIVER=580.178.04
  MEMORY_SAVER_PKG=dgx-spark-memory-saver
  MEMORY_SAVER_VER=0.4.1
  ```
  Delete the 6.17 "hold until NVIDIA ships a fixed kernel" note and point at
  `upstream/docs/recovery.md#kernel`.
- [ ] **G3.2** `bash -n site/fabric/scripts/node/bootstrap/versions.env` → no output.
- [ ] **G3.3** Commit.

### G4. Preflight gate

**Files:** `site/fabric/preflight.sh:220-240`

- [ ] **G4.1** Replace §6 with the host-baseline gate:
  ```sh
  # --- 6. host baseline: kernel, page size, kho, driver, saver, swap -----------------
  if [ "${HAVE_PINS:-0}" != 1 ] || [ -z "${KERNEL:-}" ]; then
    warn "no host pins — the host-baseline check is skipped"
  else
    for alias in $NODES; do
      read -r kr ps cmd drv < <(ssh "${SSH_OPTS[@]}" "$alias" \
        "uname -r; getconf PAGESIZE; cat /proc/cmdline; nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1" \
        2>/dev/null | paste -sd' ' -)
      [ "$kr" = "$KERNEL" ] && log "$alias: kernel $kr OK" \
        || fail "$alias: kernel '$kr' != pinned $KERNEL (upstream scripts/install-64k-kernel)"
      [ "$ps" = "$KERNEL_PAGE_SIZE" ] && log "$alias: page size $ps OK" \
        || fail "$alias: page size '$ps' != $KERNEL_PAGE_SIZE (not the 64 KiB kernel)"
      case " $cmd " in
        *" $KERNEL_REQUIRED_CMDLINE "*) log "$alias: $KERNEL_REQUIRED_CMDLINE OK" ;;
        *) fail "$alias: '$KERNEL_REQUIRED_CMDLINE' missing — RDMA registration and ~7.2 GiB of RAM; install nvidia-spark-grub-kho" ;;
      esac
      [ "$drv" = "$DRIVER" ] && log "$alias: driver $drv OK" \
        || fail "$alias: driver '$drv' != pinned $DRIVER"
    done

    for alias in $NODES; do
      ssh "${SSH_OPTS[@]}" "$alias" \
        "sudo -n dkms status -m $MEMORY_SAVER_PKG | grep -q '$MEMORY_SAVER_VER' &&
         [ \"\$(cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables 2>/dev/null)\" = Y ] &&
         swapon --show=NAME --noheadings | grep -qx /swap-64k.img" 2>/dev/null \
        && log "$alias: memory saver + swap-64k OK" \
        || fail "$alias: memory saver/swap incomplete (upstream docs/memory-profiles.md)"
    done
  fi
  ```
  THP is checked in the same block only if your read of `transparent_hugepage/enabled` proves
  reliable on this kernel; otherwise leave it to `doctor --live`, which already checks it.
- [ ] **G4.2** `bash -n site/fabric/preflight.sh` → no output.
- [ ] **G4.3** Commit.

### G5. Retire the two aligners

**Files:** `git mv site/fabric/scripts/node/host/kernel-align-fresh.sh …/kernel-align-64k.sh`, same
for the driver; rewrite the bodies.

- [ ] **G5.1** `kernel-align-64k.sh` — a thin wrapper over upstream's installer so there is one
  source of truth:
  ```bash
  #!/usr/bin/env bash
  # Align a DGX Spark onto the recipe's pinned 64 KiB host kernel.
  # Target logic is upstream's (config/kernel-trial.json + scripts/install-64k-kernel); this
  # wrapper only refuses the states that make the 64 KiB boot unsafe.
  # Run as root on the node, service stopped:  sudo bash kernel-align-64k.sh <upstream checkout>
  set -euo pipefail
  CHECKOUT=${1:?usage: kernel-align-64k.sh <path to the deployed upstream/ checkout>}
  K=7.0.0-1019-nvidia-64k
  F=7.0.0-1019-nvidia

  [[ "$(id -u)" -eq 0 ]] || exec sudo "$0" "$@"

  dpkg -s nvidia-spark-grub-kho >/dev/null 2>&1 \
    || { echo "FATAL: nvidia-spark-grub-kho missing (take the DGX OS OTA first)" >&2; exit 1; }

  "$CHECKOUT/scripts/install-64k-kernel"

  dpkg -s "linux-image-$F" >/dev/null 2>&1 \
    || echo "WARN: $F not installed — no 4 KiB rollback on this node" >&2

  grep -q '^GRUB_DEFAULT=.*'"$K" /etc/default/grub.d/zz-spark-kernel-trial.cfg \
    || { echo "FATAL: GRUB default not pinned to $K" >&2; exit 1; }

  echo "aligned to $K — reboot with the service stopped, then check:"
  echo "  uname -r; getconf PAGESIZE; grep -o kho=off /proc/cmdline"
  ```
- [ ] **G5.2** `driver-align-178.sh` — install/pin driver `580.178.04` and its 64 KiB modules
  package; hold both.
- [ ] **G5.3** `chmod +x` both; `bash -n` both → no output.
- [ ] **G5.4** Commit (`git mv` keeps history; record the retirement in G6).

### G6. Hold list

**Files:** `site/fabric/scripts/node/host/hold-existing.sh`

- [ ] **G6.1** Hold the 7.0.0-1019 set plus the 4 KiB fallback:
  ```sh
  HOLD_PKGS="linux-image-7.0.0-1019-nvidia-64k linux-modules-7.0.0-1019-nvidia-64k \
  linux-modules-nvidia-580-open-7.0.0-1019-nvidia-64k linux-headers-7.0.0-1019-nvidia-64k \
  linux-tools-7.0.0-1019-nvidia-64k linux-image-7.0.0-1019-nvidia"
  ```
  Keep the standing rule: **never** hold the `linux-*-nvidia-hwe-24.04` metas.
- [ ] **G6.2** Commit.

### G7. Docs

**Files:** `site/FROM-ZERO.md`, `README.md`, `upstream/VENDORED-AT.md`, `AGENTS.md`
(`research.md` is written in Phase H against real receipts)

- [ ] **G7.1** `FROM-ZERO.md`: insert a new §2 "Host baseline: 64 KiB kernel, swap, memory saver,
  fan control" before the fabric stage; it must start with `configure-time-sync` and end with the
  four gate values. Renumber the rest.
- [ ] **G7.2** `README.md`: replace §"This lane serves a 4 KiB-page shape" and §"Why 4 KiB pages and
  not 64 KiB" with one root cause (`CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT=y` with
  `CONFIG_CMA_SIZE_MBYTES=0`), one fix (`kho=off`, shipped as `nvidia-spark-grub-kho`), and the
  retained fallback line (`7.0.0-1019-nvidia`, **not** 6.17). Update the at-a-glance `shape` row,
  divergence rows **8**, **13**, **14**, the "three earlier claims" 7.x bullet, and the
  failure-mode table (drop "no release benchmark qualifies this shape"; add "a node reports
  4096-byte pages" and "'kho=off' missing from /proc/cmdline").
- [ ] **G7.3** `upstream/VENDORED-AT.md`: record the shape-block change and the two retired aligners
  with their re-apply recipe (regenerate via `site-values.py`).
- [ ] **G7.4** `AGENTS.md`: lane invariants (shape `tp4-ring`, no `--unqualified-shape`, 64 KiB
  host, fan control on) and the failure-mode table.
- [ ] **G7.5** No forward-looking stale claim survives:
  ```bash
  grep -rn 'unqualified-shape\|4 KiB-page shape' README.md AGENTS.md site/FROM-ZERO.md
  ```
  Only history/receipt references may remain.
- [ ] **G7.6** Commit.

**Phase G exit:** `git status` clean on `dev`; `ssh spark-0f0b '…/bin/start.sh --dry-run'` prints
`site agrees`.

---

## Phase H — Gate, serve, measure, record, promote

- [ ] **H1. Upstream's gate, on the head, with the lane down:**
  ```bash
  ssh spark-0f0b 'cd <checkout>/upstream && bin/spark --cluster-config config/cluster.json doctor --live'
  ```
  Expected: no kernel findings, no memory-saver findings, no `nodes differ` line.
- [ ] **H2. This repo's preflight:**
  ```bash
  cd deepseek-v41-flash-christopherowen && ./site/fabric/preflight.sh
  ```
  Expected: every node reports kernel / page size / `kho=off` / driver / saver+swap OK;
  `CONTRACT_DIGEST` unchanged.
- [ ] **H3. RDMA on the new kernel:**
  ```bash
  ssh spark-0f0b '<recipe>/site/gate-gid-slot.sh'
  ssh spark-0f0b 'ib_write_bw -d rocep1s0f0 …'    # one run per cable path, both directions
  ```
  Expected: one IPv4 RoCE v2 GID per routed PF; ~100+ Gb/s per path. A failure here stops the run.
- [ ] **H4. Start through the recipe's launcher:**
  ```bash
  ssh spark-0f0b 'cd <checkout>/deepseek-v41-flash-christopherowen && ./bin/start.sh'
  ```
  Expected: `site agrees: shape tp4-ring`; no `--unqualified-shape` in the rendered launch. A first
  start on a new kernel/driver can take ~45 min while kernels compile — leave it running; never
  start a second.
- [ ] **H5. Confirm the shape:**
  ```bash
  ssh spark-0f0b 'docker logs spark-ds41f 2>&1 | grep -E "GPU KV cache size|Maximum concurrency"'
  ```
  Expected: ≈16.5 GiB KV per rank; 32 sequences. **Record the token-capacity figure** — upstream's
  reference for this shape is `6,512,700 tokens` at a 16,384 budget. Per **D7** the site mitigation
  is *not* applied; if capacity is materially lower, report the number rather than re-adding it.
- [ ] **H6. No transport regressions:**
  ```bash
  ssh spark-0f0b 'docker logs spark-ds41f 2>&1 | grep -iE "NCCL WARN|invalid usage|ibv_reg_mr|Xid" | head'
  ```
  Expected: empty.
- [ ] **H7. Health:** `curl -s -o /dev/null -w '%{http_code}' http://10.69.43.170:8000/v1/models`
  → `200`; the proxy on `:4000` lists `spark-llm`.
- [ ] **H8. Warm ≥30 minutes**, then bench:
  ```bash
  ssh spark-0f0b 'cd <checkout>/upstream && bin/spark --cluster-config config/cluster.json bench'
  ```
  Record c1/c8/c16 decode, prefill at 32K/131K/262K/524K/1M, and minimum MemAvailable. Compare
  against **this lane's own 4 KiB history**, not upstream's numbers.
- [ ] **H9. Settle the 7.2 GiB question with data:** record `free -g` at idle and the boot log's
  `Memory:` line (`reserved` near 6 GiB means `kho=off` restored it; near 15.33 GiB means it did not).
- [ ] **H10. Write the `research.md` entry** — dated, with every gate receipt, the BIOS/EC versions
  the nodes ended on, the bench comparison, the D7 capacity number, and the retirement of decision
  D5 ("4 KiB because the host is pinned to 6.17") plus the new **open item F1**.
- [ ] **H11. Flip `DEPLOY_BRANCH` back to `main`** if the 1209 validation window is closed by then —
  a two-line `dev` commit required *before* promotion (`site/lane.env:34-41`).
- [ ] **H12. Commit and push `dev`.** The nodes are pinned to `dev` for the validation window; push so
  they can `git pull`. If the push is rejected, stop and report.

---

## 7. Troubleshooting

| symptom | cause | fix |
|---|---|---|
| `cluster start` refuses "the nodes run different kernels" | mixed host state | finish Phase C on the lagging node; never hand-fix one node into a different state |
| `bin/spark` fails with `fcntl` import error | CLI run on the workstation | run it on a node |
| `apt-get install` cannot satisfy the exact pinned version | archive resync (`+1`/`+2` suffix) | install the same package **names** unpinned, verify the version is the pin's kernel line, record the deviation |
| `dkms: command not found` | dkms absent (§2) | `sudo apt-get install -y dkms`, re-run the installer |
| memory saver builds but `uvm_pack_sysmem_leaf_tables` is missing | module not loaded — signature not trusted | confirm MOK enrolment (§5.1); reboot; re-check; `dmesg \| grep -i -E "key\|signature"` |
| `doctor --live` warns "running kernel/page size is outside the prepared pair" | booted the wrong entry | `grep -A1 GRUB_DEFAULT /etc/default/grub.d/zz-spark-kernel-trial.cfg`, `sudo update-grub`, reboot |
| GPU at ~500–600 MHz, ~10–12 W, no driver error | GB10 clock latch | escalate (§5.2) — needs AC removal; do not serve |
| OTA booted `7.0.0-1025-nvidia` | new default after the OTA | pin the `1019` 64 KiB entry (Phase C), reboot, re-check; never serve on 1025 |
| node unreachable after a reboot | capsule flash still running, or hung boot | poll up to 20 min; then escalate with the last successful step and `journalctl` from any captured console output |
| `cluster start` refuses "no release benchmark qualifies this shape" | `SHAPE_UNQUALIFIED` or a site shape without a reference | G2 sets `tp4-ring` + `SHAPE_UNQUALIFIED=0`; confirm the node's checkout is the pushed `dev` |
| display carve-out log line "reserve is below 768 MiB" | newer BIOS shrank the scanout reserve | expected and handled by the engine; record it, do not "fix" it |
| `doctor` reports "tracked secret-like path" | something renamed the node map to `*.local.json` | restore `config/nodes-ring4.json` |
| bench right after boot is ~30% slow | JIT warm-up | wait ~30 min; never bench cold |

---

## 8. Rollback (available throughout)

- **Kernel:** the retained `7.0.0-1019-nvidia` entry stays installed; boot it and switch the shape
  to the repointed `tp4-ring-4k` (`RECIPE_SHAPE=tp4-ring-4k` → regenerate → `SHAPE_UNQUALIFIED=1`).
- **Memory saver:** its removal guide (`docs/dkms.md#remove-and-restore-stock-uvm`) restores stock
  UVM; on 4 KiB the memory service selects the original swap by page size automatically.
- **Swap:** restore `/var/lib/spark-ds41f/kernel-64k-boot/fstab.before`; delete `/swap-64k.img` only
  when inactive.
- **Engine:** keep `spark-ds41f:1209` alongside `1209-o5` as the rollback image.
- **Firmware:** not reversible. This is why Phase A is one node at a time with the §5.2 check before
  the next node.

---

## 9. Done means

- [ ] All four nodes: `uname -r` = `7.0.0-1019-nvidia-64k`, `getconf PAGESIZE` = `65536`,
  `kho=off` on the cmdline, driver `580.178.04`, `/swap-64k.img` active, saver `0.4.1` loaded with
  packing `Y`, the OTA version uniform on all four, fan control installed (or recorded as refused and
  `fan_control=false`).
- [ ] `doctor --live` has no kernel/memory-saver findings and no `nodes differ` line.
- [ ] `site/fabric/preflight.sh` passes; `CONTRACT_DIGEST` unchanged.
- [ ] The lane serves `tp4-ring` with no `--unqualified-shape`; KV ≈16.5 GiB; 32 sequences; no NCCL
  warnings; `:8000` and the proxy on `:4000` both answer 200.
- [ ] A bench is recorded and compared to the lane's 4 KiB history; `research.md` has the dated entry.
- [ ] `dev` is clean, pushed, and contains G1–G7.
- [ ] The ledger file is complete enough that a fresh agent could resume from it alone.

---

## 10. Follow-ups (record, do not do now)

- **F1 (from D3):** delete the `tp4-ring-4k` rollback shape and its applier branch once 64 KiB has
  been validated and healthy for a settled period. Until then it is the only rollback that needs no
  package change. Track it in `research.md`'s watchlist.
- **F2 (from D7):** if H5's KV capacity is materially below upstream's `6,512,700` tokens, re-open
  the `copy_drafts_max_drafts` question as a *measured* site delta — not before.
- **F3:** promote `dev` → `main` per `AGENTS.md` (owner merges the PR; rebase-and-merge only).
- **F4:** if `fan_control` ended up `false` because the driver refused the unit, the bench numbers
  are not comparable with upstream's references — say so wherever those numbers are quoted.

---

## 11. Risks

| risk | how the run handles it |
|---|---|
| MOK enrolment needs hands on 4 consoles | batched into one escalation after all four are staged; A–D + G complete first, and the lane is left serving the 4 KiB fallback meanwhile |
| A firmware capsule hangs a node | one node at a time, workers first, head last, 20-minute poll then escalate |
| GB10 latch after a firmware update | cause removed in Phase B before any OTA; §5.2 detection after every reboot |
| Driver `580.178.04` unavailable after the OTA | escalate rather than serve on a different driver — the saver is built against the pinned one |
| The OTA makes `7.0.0-1025` the default | Phase C pins the `1019` 64 KiB entry; never serve on 1025 |
| Mixed host state | a single documented order per phase; all-four checkpoints before serving |
| `tp4-ring` sizing assumes 64 KiB at 32 seqs | upstream's qualified pair; watch the 5 GiB startup guard and the bench's minimum MemAvailable |
| Long first start (~45 min) looks hung | expected; the launcher prints progress; never start a second |
