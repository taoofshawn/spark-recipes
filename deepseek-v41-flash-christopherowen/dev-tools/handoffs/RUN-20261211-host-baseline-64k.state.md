# RUN — host baseline → upstream-qualified (64 KiB + memory saver)

Work order: `dev-tools/handoffs/HANDOFF-20261211-host-baseline-64k.md` (owner decisions D1–D7 inside).
Started: 2026-12-11. Agent: operator-agent (workstation). Branch: `dev` (validation window; nodes pull dev).

**Resume contract:** this file is the state. A fresh agent resumes from the phase log below and the
table; it never needs the prior session. Every claim in the phase log is backed by the recorded
command output of the step that made it.

## Run parameters

| item | value |
|---|---|
| Order | A→B→C→D→E→F→G→H; nodes workers-first: spark-6d24 → spark-6d90 → spark-6d14 → spark-0f0b (head last) |
| Run-local MOK password | `Ds41f-64k-MOK-20261211` |
| Target kernel | `7.0.0-1019-nvidia-64k` (5 pkgs @ `7.0.0-1019.19~24.04.2`), fallback `7.0.0-1019-nvidia` retained |
| Target driver | `580.178.04` (nodes started on `580.173.02`) |
| Target OTA | DGX OS meta `26.09.2` uniform (D1: not `26.09.3` unless 26.09.2 uninstallable — record deviation) |
| Deviations | several, all recorded in the phase log below — E/F blocked by Secure Boot (owner decision: wait for KVM devices); driver 178.04 sourced from Launchpad (live pockets superseded it); fwupd needed a udisks2 unmask/mask dance; A3 hold-ordering bug fixed; fallback needs its own NVIDIA modules package; /swap.img header anomaly + repair; 6d24 rebooted while serving (post-run incident, recovered) |

## Node table (final, 2026-12-11 — PARKED state)

| node | OTA | kho pkg | kernel (booted) | PAGESIZE | driver | swap | saver | fan | MOK staged | MOK enrolled | notes |
|---|---|---|---|---|---|---|---|---|---|---|---|
| spark-0f0b (rank0, head) | 26.09.2 held | 1.0-1 | 7.0.0-1019-nvidia (64k pkg GRUB-pinned too) | 4096 | 580.178.04 | /swap.img 16G active | not installed (MOK) | staged only | **yes** | no (open item) | BIOS 0ACUM028 |
| spark-6d14 (rank1) | 26.09.2 held | 1.0-1 | 7.0.0-1019-nvidia | 4096 | 580.178.04 | /swap.img 16G active | not installed (MOK) | staged only | **yes** | no (open item) | BIOS 0ACUM028 |
| spark-6d90 (rank2) | 26.09.2 held | 1.0-1 | 7.0.0-1019-nvidia | 4096 | 580.178.04 | /swap.img 16G active | not installed (MOK) | staged only | **yes** | no (open item) | BIOS 0ACUM028; CX7 fw 28.45.4028 (others 28.50.1002) |
| spark-6d24 (rank3) | 26.09.2 held | 1.0-1 | 7.0.0-1019-nvidia | 4096 | 580.178.04 | /swap.img 16G active | not installed (MOK) | staged only | **yes** | no (open item) | BIOS 0ACUM028 |

Both kernels of the pair are installed + GRUB-pinned on every node (64k entry pinned in
`zz-spark-kernel-trial.cfg` was repointed to the fallback entry for the parked window — flip it
back at the MOK enrollment). 23 holds each. `kho=off` on every cmdline (both flavours).

## Before-state receipts (2026-12-11, all four probed)

- Lane stopped (A1): `bin/stop.sh` from workstation — containers removed, `0` on all four, memguards `inactive`.
  Note: stop.sh's upstream `cluster stop` delegation printed a path error on the workstation (`cd: …code/spark-recipes/…upstream: No such file or directory`); containers/memguards verified directly by SSH instead.
- All four: `6.17.0-1032-nvidia`, pagesize `4096`, driver `580.173.02`, 121 GiB Mem, `free -g` available 116.
- SecureBoot enabled on all four; `dkms` absent on all four; swap = `/swap.img` 16G file.
- BIOS/EC/SoC/PD: 6d24 + 6d90 BIOS `5.36_0ACUM027`; 6d14 + 0f0b BIOS `5.36_0ACUM018`; EC `0x03000508`,
  SoC/UEFI `0x02009b0b`, PD `0x00000516` everywhere; CX7 fw `28.45.4028`; dbx `20230501`.
- Boot log `Memory:` (spark-6d24, journal): `Memory: 127348024K/133828484K available … 6324652K reserved`
  → **6.03 GiB reserved** on the 4 KiB kernel. Other three assumed same-era; re-check per node in A2 repeats.
- Uptimes 5w2d at run start; lane had been serving `spark-ds41f:1209-o5`, shape `tp4-ring-4k`.

## Phase log

### A1 — lane stopped (done 2026-12-11)
`./bin/stop.sh` → logs captured to `logs/`, 4 containers removed, verified `0` via `docker ps -a` on all four;
`spark-ds41f-memguard.service` `inactive` on all four.

### A2 — before-state recorded (done 2026-12-11)
Table above + receipts. All four probed read-only.

### A3 — OTA meta upgrade (in progress; spark-6d24 done)
Per-node log below. Order: 6d24 → 6d90 → 6d14 → 0f0b.

**spark-6d24 (2026-12-11):**
- Was already 26.09.2. `apt-get install dgx-spark-ota-update-meta=26.09.2` → no-op; full-upgrade
  **moved the meta to 26.09.3** (candidate is newer; the work order's A3b holds the pin only
  after full-upgrade — too late). **Lesson for the remaining nodes: `apt-mark hold` the meta
  BEFORE full-upgrade.** Downgraded back: `apt-get -y --allow-downgrades --allow-change-held-packages
  install dgx-spark-ota-update-meta=26.09.2`, then re-hold (the transaction drops the hold).
- full-upgrade: 415 upgraded, 1 newly installed, **0 removed**; held packages (6.17 kernel set,
  580.173.02 driver components, hwe metas — the old site freeze) untouched. No `7.0.0-1025`
  kernel installed. Final meta state: **26.09.2, held**; `nvidia-spark-grub-kho 1.0-1` installed.

**A4 spark-6d24 (2026-12-11):** fwupd refused to stage: `uefi_capsule` plugin flags
"UEFI ESP partition not detected" — root cause in journal: `Unit udisks2.service is masked`
(headless hardening); fwupd needs UDisks2 to find the ESP. **Deviation:** unmask+start udisks2,
restart fwupd, stage, then re-mask udisks2 before the flashing reboot (no file edited).
Capsules staged to `/boot/efi/EFI/UpdateCapsule/` (3): EC `3d13c989…` (0x03000508→**0x03000d07**),
SoC `b488217b…` (0x02009b0b→**0x02009e0f**), PD `dd1a238a…` (0x00000516→**0x00000519**).
`fwupdmgr update` was run with `N` (decline auto-reboot) so the mask is restored first; the
flashing boot is the manual `sudo reboot` that followed. Reboot issued; waiting for node.

**A5/A6/A7 spark-6d24 (2026-12-11, node back after 502 s):**
- A5: `6.17.0-1032-nvidia`, `kho=off` on cmdline, `4096` — OTA did not change the boot kernel. `fwupdmgr get-updates` → "No updates available".
- A6: idle P8 @ 253 MHz / 5.1 W (normal idle; max SM 3003 MHz). **Load probe** (20 s matmul in the
  spark-ds41f:1209-o5 image): **1989 MHz / 43.9 W — not latched** (≤2000 MHz is the cluster's H2
  `nvidia-gpu-clocks` lock, not the 500–600 MHz latch signature).
- A7: `BootOrder: 0004,0002`; `Boot0004* ubuntu` first, PXE second — no change needed.
- Firmware after flash: BIOS **5.36_0ACUM028** (was 0ACUM027); boot-log `Memory:` reserved
  6,324,676K ≈ 6.03 GiB (unchanged); chrony not yet installed (systemd-timesyncd active — Phase B).
- 6d24 Phase A state: **26.09.2 held, full-upgrade done, capsules flashed, kernel healthy.**

**spark-6d90 (2026-12-11):** A3 hold-first: meta held before full-upgrade — **26.09.2 kept, no
downgrade needed** (426 upgraded, 0 removed, 0 newly; kho 1.0-1; no 1025 packages). A4: same
udisks2 unmask/mask dance; 3 capsules staged (same GUIDs as 6d24). Reboot: down 5 s → back in
507 s. A5: `6.17.0-1032-nvidia`, `kho=off`, `4096`; "No updates available"; BIOS **5.36_0ACUM028**;
reserved 6,324,672K ≈ 6.03 GiB. A6 load probe: **1982 MHz / 40.9 W — healthy**. A7: `0004,0002`,
ubuntu first. 6d90 Phase A **done**.

**spark-6d14 (2026-12-11, first 26.04.1 node):** A3: meta 26.04.1 → **26.09.2** (1 upgraded +
1 newly installed — `nvidia-spark-grub-kho 1.0-1` came with the meta), held before full-upgrade;
**459 upgraded, 0 removed, 0 newly**; no 1025 packages (but 5 old kernels remain installed on
disk: 6.11.0-1014, 6.17.0-1021/1026/1029/1031 + 1032). A4: same 3 capsules (EC/SoC/PD, 0ACUM018
jumps two+ BIOS versions). **Reboot took >20 min to come back** (multi-version flash; the poll
hit the work order's 20-min mark and the direct check found the node up at +23 min — BIOS
0ACUM028, "No updates available"). A5: `6.17.0-1032-nvidia`, `kho=off`, `4096`; reserved
6,324,740K ≈ 6.03 GiB. A6 load probe: **1969 MHz / 41.6 W — healthy**. A7: `0001,0003`, ubuntu
first. 6d14 Phase A **done**. Lesson: after a multi-version BIOS jump expect ~25 min; poll 30 min.

**spark-0f0b head (2026-12-11):** A3: meta 26.04.1 → **26.09.2** + kho 1.0-1 arrived with it, held
before full-upgrade; **472 upgraded, 0 removed**; no 1025 packages. A4: 3 capsules staged; first
boot applied EC+SoC but **PD stayed at 0x00000516** (ESRT applied one capsule short) — re-staged
and rebooted (151 s); second boot completed PD. CX7 NIC firmware on the head/6d24/6d14 reads
**28.50.1002** (came with the SoC capsule), **6d90 still 28.45.4028** — preflight treats CX7 fw
drift as WARN only; fabric is out of scope, recorded here. A6 load probe after both reboots:
**1982 MHz / 43.1 W — healthy**. BootOrder `0001,0003`, ubuntu first.

### A8 — all-four checkpoint (passed 2026-12-11)

| check | 6d24 | 6d90 | 6d14 | 0f0b |
|---|---|---|---|---|
| OTA meta | 26.09.2 held | 26.09.2 held | 26.09.2 held | 26.09.2 held |
| nvidia-spark-grub-kho | 1.0-1 | 1.0-1 | 1.0-1 | 1.0-1 |
| kernel / pages / kho=off | 6.17.0-1032-nvidia / 4096 / yes | same | same | same |
| driver | 580.173.02 | same | same | same |
| BIOS | 5.36_0ACUM028 | same | same | same |
| EC / SoC / PD | 0x03000d07 / 0x02009e0f / 0x00000519 | same | same | same |
| CX7 fw | 28.50.1002 | **28.45.4028** | 28.50.1002 | 28.50.1002 |
| fwupd "No updates" | yes | yes | yes | yes |
| load probe | 1989 MHz | 1982 MHz | 1969 MHz | 1982 MHz |
| boot order | ubuntu first | ubuntu first | ubuntu first | ubuntu first |

**Phase A complete.** All four uniform at DGX OS 26.09.2 + current firmware; no 1025 kernel
installed anywhere; no latch.

### B — configure-time-sync (done 2026-12-11, all four)

`sudo scripts/configure-time-sync` from the node checkouts. All four: chrony `active`,
`Leap status: Not synchronised` (STA_UNSYNC set — the kernel never writes the hardware clock),
`rtcsync` absent from chrony.conf, script prints "chrony keeps the time; the kernel no longer
writes the hardware clock". systemd-timesyncd removed (chrony replaces it).

### C — 64 KiB kernel, driver, GRUB pin (done 2026-12-11, all four; 6d24→6d90→6d14→0f0b)

**Driver 178.04 sourcing deviation (record once, applies to all four):** the pinned driver
`580.178.04-0ubuntu0.24.04.1` is **absent from the live pockets** (noble-updates moved to
580.196.07; only `nvidia-firmware-580-580.178.04` remains name-versioned there). The archive's
`linux-modules-nvidia-580-open-7.0.0-1019-nvidia-64k` is the `+2` resync and **strictly bounds**
`nvidia-kernel-common-580 >= 580.178.04, <= 580.178.04-1` — the CUDA repo's `580.178.04-1ubuntu1`
fails that bound; only Canonical's `580.178.04-0ubuntu0.24.04.1` satisfies it. **No substitution:
sourced Canonical's exact build from Launchpad** (source `nvidia-graphics-drivers-580`,
`580.178.04-0ubuntu0.24.04.1`, prerelease-drivers builds 33482155/33482154, arm64 + all; 13 debs
kept in local scratch `.research/nvidia-17804/`, staged per node to `/root/nvidia-17804/`, one
apt transaction + `nvidia-firmware-580-580.178.04` from noble-updates). Work-order C5's literal
command (`apt-get install nvidia-driver-580-open=580.178.04-…`) is unsatisfiable by version
string; the component set was installed instead (the meta is not installed — matches the
pre-migration state).

Per node: unhold the 173.02 freeze → install 178.04 set → `sudo scripts/install-64k-kernel`
(5 pkgs @ `7.0.0-1019.19~24.04.2`; modules pkg `+2` — the documented archive resync, accepted by
doctor) → GRUB pin `/etc/default/grub.d/zz-spark-kernel-trial.cfg` → fallback
`linux-image-7.0.0-1019-nvidia` installed → full hold reset (old freeze retired, hwe metas
unheld/removed) → **22 holds**: ota meta, 64k set + fallback, the 178.04 driver component set →
reboot. Old firmware packages (580.173.02/580.142) purged. Removals observed only in the allowed
classes (6.17-line modules, 173.02 meta, old firmware).

**C7 checkpoint (all four identical):** `7.0.0-1019-nvidia-64k` / `65536` / `kho=off` /
driver `580.178.04` / 22 holds. Boot log reserved: **4,129,792K ≈ 3.94 GiB** (6d24; was
6.03 GiB on 6.17-4k) — `kho=off` has restored the RAM; the 15.33 GiB hazard is not present.

### D — swap + memory policy (done 2026-12-11, all four) — after a vendor-closure fix

**Closure gap found and fixed first:** `scripts/configure-swap` reads
`host/kernel-memory/{spark-ds41f-kernel-memory,spark-ds41f-kernel-memory.service}`, which the
vendored closure did NOT carry (`extract.py` TREES had only `host/recovery/`; its "rest of host/
is site kitchen" assumption is wrong — configure-swap is a serve-time script). Fixed in
**dev `e3ffd15`**: the three `host/kernel-memory/` files vendored from the pin (git blob SHAs
verified identical: 00772711002c / 6eaa6526a52f / 29b8288b3266; no CR bytes) and `host/kernel-memory`
added to `extract.py`'s TREES. Pushed; all four nodes `git pull --ff-only` → `e3ffd15`.

Then on all four: `sudo scripts/configure-swap` (16 GiB `/swap-64k.img`, 64 KiB signature OK;
`/swap.img` → `noauto`; backup `/var/lib/spark-ds41f/kernel-64k-boot/fstab.before`) +
`systemctl start spark-ds41f-kernel-memory.service`.

**D2 verification (all four identical):** `/swap-64k.img` active (16G file; `/swap.img` also still
active until the next boot — fstab noauto takes effect then), service `active`, THP `[never]`,
`vm.min_free_kbytes=45166` (exact pin).

### E1 — fan control install to the MOK-staging point (done 2026-12-11, all four)

Per node: `apt-get install git build-essential dkms mokutil openssl python3` (dkms/build-essential
were absent) → `sudo scripts/install-fan-control` → **exit 2 by design** (Secure Boot, key not
enrolled; key pair created at `/root/.local/share/dgx-spark-fan-control/keys/{MOK.der,MOK.priv}`,
clone at `/root/projects/dgx-spark-fan-control` @ v0.1.5) → DKMS signing pair added to
`/etc/dkms/framework.conf` (upstream guide §3a operator step; the script refuses to write the
system-wide signing config itself — **deviation note:** the agent performed this documented
operator step, guarded append, identical on all four) → key staged with
`mokutil --import` + run-local password → **`mokutil --list-new` shows the key on all four**
(SHA1 `e6:08:36:f1:dd:55:11:d3:4b:b9:60:ed:d2:93:d9:f3:af:f1:4c:62`).

**Next: the one human step (§5.1)** — MokManager enrollment at each node's console during the
reboot. Keystrokes: **Enroll MOK → Continue → Yes → password `Ds41f-64k-MOK-20261211` → Reboot**.
Agent reboots the nodes one at a time (workers first) and verifies `--list-enrolled` per node.

**E4 outcome (2026-12-11): owner BLOCKED the enrollment** — no keyboard/monitor connected; the
run proceeds on the work order's §5.1 contingency. Consequences:

- **Fan control (E2/E3) stops at the staging point.** Nothing was registered in DKMS (the script
  exits before `dkms add`), so no half-state: key pair + `framework.conf` signing lines persist
  and the staged MOK keys remain staged (`--list-new` still shows them). After a later enrollment,
  re-running `sudo scripts/install-fan-control` completes E2/E3, then `scripts/install-memory-saver`
  completes F. `host.fan_control` stays `false` (bench numbers not comparable with fan-curve
  references — upstream follow-up F4).
- **Memory saver (F) is blocked** — it refuses to run until the key is enrolled. No F steps done.
- **`tp4-ring` cannot serve** (it requires the memory saver). The lane serves the **retained
  4 KiB fallback on the repointed `tp4-ring-4k` rollback shape** (kernel `7.0.0-1019-nvidia`,
  4096 pages, no saver — the shape G1.2 builds for exactly this).
- **Phase G runs in contingency form:** `RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30`
  reproduces the served tree; `site/lane.env` stays `tp4-ring-4k` + `SHAPE_UNQUALIFIED=1` (no flip
  to `tp4-ring`). GRUB is repointed from the 64 KiB default to the retained 4 KiB entry on all
  four and the nodes reboot (lane already down), so the hosts match the served shape.
- **OPEN ITEM (owner action needed):** enroll the staged MOK at four consoles
  (Enroll MOK → Continue → Yes → `Ds41f-64k-MOK-20261211` → Reboot), then: re-run
  `install-fan-control` on all four, `install-memory-saver` on all four, verify packing `Y`,
  repoint GRUB to the 64 KiB entry, `RECIPE_SHAPE` unset (→ `tp4-ring`) + regenerate +
  `SHAPE_UNQUALIFIED=0`, restart, bench. Tracked in `research.md`'s watchlist (Phase H).

### Parking reboot — fallback kernel + swap repair (2026-12-11, all four)

GRUB pin repointed to the retained `7.0.0-1019-nvidia` entry on all four (`zz-spark-kernel-trial.cfg`,
`update-grub`, workers first), rebooted. **All four now: `7.0.0-1019-nvidia` / 4096 / `kho=off` /
driver `580.178.04` / memory service active / `/swap.img` active (16G)**; `/swap-64k.img` remains
on disk inactive; BootOrder ubuntu-first everywhere.

Two things a resumer must know:

1. **The fallback kernel needs its own NVIDIA modules package.** `linux-modules-nvidia-580-open-7.0.0-1019-nvidia`
   (`7.0.0-1019.19~24.04.2+2`) was NOT part of C3 (the work order installs only the image) — a
   fallback boot without it has NO GPU driver (`nvidia-smi` fails). Installed + held on all four
   (23 holds now); `hold-existing.sh` updated (dev `8228a95`).
2. **`/swap.img` swap-header anomaly (writer unidentified, one-time per node).** Each node's FIRST
   64 KiB boot left `/swap.img` reformatted with a **64 KiB swap signature** (mtime = that boot,
   before any site tooling existed; `configure-swap` never touches `/swap.img`; no systemd unit,
   init script or cron references mkswap — the writer is in binary/boot code not found). On the
   fallback boot the memory service then fails (`swapon: swap format pagesize does not match`)
   and NO swap is active. **Repair on any fallback boot:** `sudo mkswap /swap.img && sudo
   systemctl start spark-ds41f-kernel-memory.service`. Harmless on 64 KiB boots (the service uses
   `/swap-64k.img`; `/swap.img` is `noauto`). Applied on all four; service `active`, swap active.

Also: running `mkswap` on `/swap.img` while it is still **active** silently fails (observed on the
three nodes still on the 64 KiB kernel) — deactivate first (`swapoff`) or repair after the
fallback boot.

### Phase G + H (done 2026-12-11, contingency form)

- **G:** site-values.py env-driven shape (`RECIPE_SHAPE`, default `tp4-ring`; the 4 KiB block
  only when named, repointed at the fallback kernel) — `2628b2e`; lane.env parked-state comments
  `defd62a`; versions.env pair pins `b3fad26`; preflight host-baseline gate `633ed0b` (+ read fix
  `8388b3f`: /proc/cmdline contains spaces — emit kho as a token); aligners retired
  `8952148`; hold-existing.sh `c5c5b43` + `8228a95`; docs `588e648`. G-exit: `bin/start.sh
  --dry-run` on the head prints **`site agrees: shape tp4-ring-4k, container spark-ds41f, image
  spark-ds41f:1209-o5, branch dev @ 8228a95`**; all four nodes pulled to `8228a95`.
- **H1:** `doctor --live` on the head: "configuration OK; live cluster matches with 8 warnings"
  — kernel matches the served shape on all four, no `nodes differ`, saver/64k are recommendations
  only (correct on the fallback).
- **H2:** preflight passes all four (kernel/page/kho/driver/service+swap OK, 23 holds);
  `CONTRACT_DIGEST ebb97333…` unchanged.
- **H3:** `gate-gid-slot.sh` PASS; `ib_write_bw` 4096 B, both directions: head↔6d14 93.9/95.3 Gb/s,
  head↔6d24 100.5/95.0 Gb/s.
- **H4:** `./bin/start.sh` — guard clear, `site agrees`, API ready **+69.4 s** (warm JIT bind-mount
  caches; no cold compile from the kernel change). `--unqualified-shape` present (correct for the
  parked tp4-ring-4k).
- **H5:** `GPU KV cache size: 12,032,860 tokens, Maximum concurrency: 11.48x` — the parked shape's
  expected figure (upstream's 6,512,700 reference belongs to `tp4-ring` and applies only after the
  flip; F2 watches it).
- **H6:** 0 NCCL WARN / invalid usage / ibv_reg_mr / Xid lines on all four logs.
- **H7:** `:8000` 200; proxy `:4000` 200 serving `spark-llm` (the proxy container had been left
  down after A1 — recreated with `docker compose up -d --build`, `BACKEND_MODEL=deepseek-v41-flash`).
- **H8:** bench receipts `upstream/results/private/bench/20261211T134306Z` (quality+decode) and
  `20261211T135458Z` (`--full --prefill-sizes`, 2 h05 m): quality 5/5; decode at/above the 4 KiB
  history (prose-c1 81.0 vs 76.0, c8 445.7 vs 372.5, c16 643.3 vs 559.0); prefill 131072
  **8001.5 tok/s (+3.8 % vs 7708.5)**, 1M median 7522.0; min MemAvailable 20.85–23.33 GiB, swap
  growth 0. Measured on NVIDIA's curve (no fan control — F4 caveat).
- **H9:** boot-log reserved: 6.17-4k 6.03 GiB → 7.0-64k+`kho=off` **3.94 GiB**; fallback boot
  6.03 GiB. Idle-at-rest `free -g` on the head: available 21 GiB (weights resident).
- **H10:** research.md 2026-12-11 entry written (the durable summary; this ledger holds the raw steps).
- **H11:** `DEPLOY_BRANCH` stays **`dev`** — the validation window is NOT closed (`tp4-ring` has
  not served; its gates + bench belong to the post-MOK flip). The two-line flip-back to `main`
  happens before promotion (owner-run, F3).
- **H12:** all commits pushed to `origin/dev`.

**Run end state:** lane SERVING `tp4-ring-4k` on the fallback kernel on all four; `spark-llm` on
`:4000` verified by a live chat round-trip. Deviation register: D1 held at 26.09.2 (ordering bug
fixed); driver sourced from Launchpad (no substitution); udisks2 unmask/mask dance for fwupd;
host-recovery items NOT applied (out of work-order scope; doctor's recommendations stand);
fan_control stays false; the proxy recreation; the /swap.img anomaly + repair.

### Incident (2026-12-11, post-run): unnecessary reboot of 6d24 while the lane was serving

**What happened:** after the run was complete, a stale cached SSH read was mistaken for live node
state, and Phase C was wrongly re-run on spark-6d24 (`install-64k-kernel` — idempotent, no harm —
plus a GRUB repoint to the 64k entry and a reboot) **while the lane was serving**. The reboot
killed rank 3's container mid-ring; the other three kept theirs, leaving a broken ring and a
mixed-kernel fleet (6d24 on 64k + 65536 pages, the rest on the fallback).

**Recovery (all verified):**
1. Repointed 6d24's GRUB pin back to the fallback entry (`gnulinux-…-7.0.0-1019-nvidia-advanced…`),
   rebooted → back in 62 s on `7.0.0-1019-nvidia` / 4096 / `kho=off` / 580.178.04, `/swap.img`
   active, memory service active (no swap anomaly this time).
2. `./bin/stop.sh` from the workstation — captured the four engine logs, **removed all four
   containers** (including 6d24's `Exited (1)` one), verified 0 everywhere; memguards inactive.
3. `./bin/start.sh` → `site agrees`, API ready at **+70.5 s**, steady memguards on all four,
   `/v1/models` 200, proxy `:4000` 200, KV line **12,032,860 tokens / 11.48×** (the parked
   shape's expected figure), 0 mixed-kernel refusals.

**End state = the intended parked state, restored:** all four uniform on the fallback kernel,
lane serving `tp4-ring-4k`, MOK keys staged, KVM enrollment pending.

**Lessons (for any future agent on this run):**
- **Never trust a cached/stale read for node state** — every gate check in this ledger ends with
  a fresh SSH probe for exactly this reason.
- **Never reboot a node while the lane is serving** — one rank leaving the ring takes the whole
  engine down; the work order's "stop the lane first" ordering exists for the DRAM-compaction
  reboot and applies to every reboot.
- The parked state (fallback kernel + `tp4-ring-4k`) is the ONLY servable configuration until the
  MOK is enrolled: booting any node into 64k without the saver leaves that node unable to serve
  ANY shape and breaks the fleet's kernel uniformity. The MOK runbook's per-node order (repoint
  GRUB → enroll → verify 64k → install fan+saver on that node) handles this correctly one node at
  a time with the lane down.

### Post-run correction: MOK staging was silently discarded (2026-12-11, run end)

`mokutil --list-new` read **0 on all four** at run end — the unattended parking reboots ran each
node past the MokManager prompt, and the timed-out pending request was **discarded** (it does not
survive a declined screen on this firmware; it survived nothing because no console was attached).
The key pair itself is intact on every node (`/root/.local/share/dgx-spark-fan-control/keys/`),
so the keys were **re-staged** (`mokutil --import` + the run password); `--list-new` = 1 on all
four again. **The owner's enrollment window is therefore: the NEXT boot of each node, one console
session, before any further unattended reboot.** Keystrokes unchanged: Enroll MOK → Continue →
Yes → `Ds41f-64k-MOK-20261211` → Reboot.

**Re-stage count:** 6d24 needed a third staging after the incident's two reboots (2026-12-11 late)
— every unattended boot discards the pending request. Before each KVM session, re-run the §1
`--list-new` check from the runbook; if a node reads 0, re-stage with the one-liner there (the key
pair never expires).

### Fleet handoff for the KVM window (2026-12-11, evening)

Owner will run the four enrollments one node at a time when the WiFi KVM devices arrive
(runbook: `dev-tools/handoffs/MOK-ENROLLMENT-RUNBOOK-20261211.md`). Fleet prepped:

- **Lane DOWN**: `bin/stop.sh` → 0 containers on all four, memguards inactive. (The launcher-stop
  delegation still prints its known Windows path error; removals verified directly.)
- **GRUB pins pre-repointed to the 64k entry on all four** (`zz-spark-kernel-trial.cfg`,
  `update-grub`, verified) — each enrollment reboot boots straight into 64 KiB; one console screen
  per node. NOTE: any unattended reboot during this window boots a node into 64k WITHOUT the
  saver — that node serves nothing until its enrollment + installs complete; the fleet is down
  anyway, and the runbook's per-node order absorbs it.
- **Staging verified**: `--list-new` = 1 on all four; `/swap-64k.img` present (16 GiB) on all four.
- Agent side after each node's enrollment: install-fan-control → enable service →
  install-memory-saver → packing `Y` → CUDA check (runbook §3). Fleet finish (§4): regenerate
  `tp4-ring`, flip lane.env, restart, proxy up, doctor, bench.

### Serial-console test (2026-12-11, night): firmware does NOT mirror to the owner's terminal

Owner sat at the 6d24 terminal through a staged reboot: saw GRUB's `Loading ramdisk`, the NVIDIA
logo, then the login prompt — **no pre-GRUB output at all** (no POST, no `Press any key to perform
MOK management`). Two conclusions: (1) MokManager renders on the firmware's display path (HDMI)
only, and the request was consumed by its ~10 s timeout twice now; (2) the owner's terminal is a
Linux-side console (kernel output is `quiet`, so GRUB text + login is all it ever shows). Linux
ttys can never show pre-boot output, and enabling the firmware's console redirection would itself
require a visible firmware screen. **The KVM devices (HDMI + HID) are the only path** — runbook
unchanged, re-staged after every consumed attempt (staged=1 on 6d24, kernel 7.0.0-1019-nvidia-64k).

### KVM enrollment #1 — spark-6d24 COMPLETE (2026-12-11, night)

Owner enrolled the MOK from the AURGA Connect KVM (HDMI + USB) after two fixes: `mokutil --timeout
120` (NVRAM-persisted; the 10 s default was uncatchable through the KVM) and pre-connecting the
viewer before the reboot. Verified: fingerprint `e6:08:36:f1…`, `CN=DGX Spark local module signing`
in `--list-enrolled`; `mokutil --test-key` → already enrolled.

- **Fan control: REFUSED by the unit.** Module built, signed, loaded (MOK path proven working), but
  the driver's EC gate rejected the probe (`packet submit operation=0x1 status=0x5` → -EIO →
  "refusing fan-floor cooling device"). Script cleaned up after itself (no service, no
  modules-load conf, module unloaded). `host.fan_control` stays `false` — work-order E2/E3
  contingency; serving unaffected; bench numbers stay on NVIDIA's curve (F4 caveat).
- **Memory saver: INSTALLED and LOADED.** Two gotchas a resumer must know:
  1. `nv-monitor.service` (DGX dashboard monitor, enabled) holds `/dev/nvidia-uvm` and **restarts
     when killed** — stop the unit properly (`systemctl stop nv-monitor.service`) before the
     install's module-swap step, or the load fails with "Stop GPU clients first".
  2. If the installer aborts mid-way ("Stop GPU clients first"), rerunning it **silently exits** at
     `test ! -e /usr/src/dgx-spark-memory-saver-0.4.1` (set -e, no message). Recovery = complete the
     script's remaining steps manually: `dkms install -m dgx-spark-memory-saver -v 0.4.1 -k
     7.0.0-1019-nvidia-64k --force` → `depmod -a <k>` → `update-initramfs -u -k <k>` →
     `modprobe -r nvidia_uvm && modprobe nvidia_uvm` (with nv-monitor stopped).
- Verified: dkms `0.4.1, 7.0.0-1019-nvidia-64k: installed`; packing **Y**; srcversion
  `37A4D127AE60F1F3AE60A02`; `update-initramfs` regenerated for the 64k kernel; CUDA
  `torch.cuda.is_available()` True.

**6d24 end state: 64k kernel / 65536 / kho=off / 580.178.04 / MOK enrolled / saver 0.4.1 packing Y /
CUDA OK / fan refused (recorded).** Remaining: 6d90 → 6d14 → 0f0b (same flow; GRUB pins pre-repointed,
staging live — re-check `--list-new` per node before rebooting).

### KVM enrollment #2 — spark-6d90 COMPLETE (2026-12-11, night)

Same flow, clean run: `--timeout 120` set first (the 6d24 lesson), staged, owner enrolled at the
screen first try. Fan control **EC-refused again** (same `status=0x5` → -EIO gate; no leftovers).
Memory saver: first pass left the module on disk but stock UVM loaded (the script's silent-abort
path); completed with `modprobe -r nvidia_uvm && modprobe nvidia_uvm` (nv-monitor already
stopped). Verified: packing **Y**, CUDA True, dkms installed, srcversion matches the pin.
**6d90 end state: identical to 6d24.** Remaining: 6d14 → 0f0b.

### KVM enrollment #3 — spark-6d14 COMPLETE (2026-12-11, night)

Cleanest run yet: enrolled at the screen first try; fan EC-refused as on the others (module loads,
unit refused, clean cleanup); saver installed AND swapped in the same pass (nv-monitor stopped
first), packing **Y** immediately, no manual completion needed. CUDA True. srcversion matches pin.
**6d14 end state: identical to 6d24/6d90.** Remaining: 0f0b (head) — last one.

### KVM enrollment #4 — spark-0f0b (head) COMPLETE; ALL FOUR MIGRATED (2026-12-11, night)

Took three attempts: attempt 1's `--timeout 120` never landed (set in the same SSH chain as the
reboot — raced the shutdown) and the HDMI was loose, so the 10 s screen was missed; attempt 2 was
staged + timeout-verified (NVRAM attrs=7, 120 s) but the owner missed the screen again; attempt 3
succeeded. Lesson: **set `--timeout` in its own SSH command and verify the NVRAM variable BEFORE
the reboot chain** (the `python3 -c` efivars check). Fan EC-refused as on the other three; saver
installed and swapped same-pass (nv-monitor stopped first), packing **Y**, CUDA True, srcversion
matches the pin.

**ALL FOUR MIGRATED (2026-12-11, night):** every node `7.0.0-1019-nvidia-64k` / 65536 / kho=off /
580.178.04 / MOK enrolled (CN=DGX Spark local module signing) / saver 0.4.1 loaded, packing Y /
CUDA True. Fan EC-refused on all four (recorded; fan_control stays false; F4 caveat applies to
bench comparability). The tp4-ring flip sequence is next (runbook §4): regenerate, flip lane.env,
restart, proxy, doctor, bench.

### GB10 CLOCK LATCH — ALL FOUR NODES (2026-12-11, ~23:00)

**The work order's §5.2 escalation happened, fleet-wide.** First `tp4-ring` boot reached API-ready
(+356 s) and served 200s, but `doctor --live` errored: every GPU at 513–702 MHz / 4–6 W at rest;
under a matmul probe they read **611 / 656 / 702 / 611 MHz at 11–12 W, P0, no clock-event reason,
no driver error** — the exact §5.2 latch signature on all four nodes, after the EC/SoC/PD firmware
updates (Phase A). Warm reboots do NOT clear this (EC keeps power through them); **removing AC for
≥1 minute per node is the only documented fix.** Lane stopped (`bin/stop.sh`, 0 containers).

Phase B's `configure-time-sync` removed the *documented cause* (the kernel RTC write), but the
latch mechanism has other triggers — the recovery.md correlate here is "right after firmware
updates", which is exactly this fleet's state (BIOS 0ACUM018→028, EC 508→d07, SoC b0b→e0f, PD
516→519, CX7 4028→501002 on three nodes). All four went through the SAME capsule set; all four
latched. Not correlated with the saver/fan modules (6d24 latched checks were done pre-panic;
all four latched regardless of module order).

**Owner action required (hands on power, one node at a time):** for each node — shut down
(`sudo poweroff` from SSH), unplug AC for ≥1 minute, plug back in, power on, wait for SSH.
Verify per node: idle ~250 MHz is FINE (P8 idle); the test is `doctor --live` after the fleet is
back, or the load probe (1980+ MHz under matmul = healthy).

**After the AC walk, the resume is exactly H4 onward:** `bin/start.sh` (tp4-ring @ d038695,
`site agrees`, no unqualified flag) → KV line (expect ≈16.5 GiB / 32 seqs; boot line printed
16,126,901 tokens / 15.38× on the latched boot — recheck after power cycle) → doctor → bench.

### RUN COMPLETE (2026-12-12, ~06:20Z) — `tp4-ring` serving on the qualified host

The AC power walk cleared the latch on all four (1969–1989 MHz under load). Lane restarted on
`tp4-ring` @ `d038695`: API +73.2 s, doctor configuration OK (no clock/kernel/saver findings),
KV 16,126,901 / 15.38×, 0 transport warnings, `:8000`+`:4000` 200, preflight green, digest
unchanged, reserved 3.94 GiB on all four. Qualifying bench receipt `20261212T041511Z` (research.md
has the full comparison table): quality 5/5; decode at-or-above the 4 KiB history at every shared
point (prose +7–19 %); 32-seq points new (prose-c32 753.5, code-c32 851.1); prefill 131K 8085.2
(+4.9 %), 1M 7635.3; admission ok/0 preemptions; min MemAvailable 12.4–14.9 GiB, swap 0.

**Open items:** F1 (delete tp4-ring-4k after a settled healthy period — one boot is not enough);
F3 (owner promotes: flip-back to main + rebase-merge PR — the validation gates are green);
`fan_control` stays false (EC-refused on all four — driver's firmware gate, not signing; F4
caveat applies to all bench comparisons vs fan-curve references); nv-monitor still enabled
(stopped during installs; it re-grabbed UVM only at install time — harmless at runtime).
