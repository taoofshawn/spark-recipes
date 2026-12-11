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
| Deviations so far | none |

## Node table (current state — update after every phase)

| node | OTA | kho pkg | kernel | PAGESIZE | driver | swap-64k | saver | fan | MOK staged | MOK enrolled | notes |
|---|---|---|---|---|---|---|---|---|---|---|---|
| spark-0f0b (rank0, head) | 26.04.1 | — | 6.17.0-1032-nvidia | 4096 | 580.173.02 | — | — | — | no | Canonical only | BIOS 5.36_0ACUM018 |
| spark-6d14 (rank1) | 26.04.1 | — | 6.17.0-1032-nvidia | 4096 | 580.173.02 | — | — | — | no | Canonical only | BIOS 5.36_0ACUM018 |
| spark-6d90 (rank2) | 26.09.2 | 1.0-1 | 6.17.0-1032-nvidia | 4096 | 580.173.02 | — | — | — | no | Canonical only | BIOS 5.36_0ACUM027 |
| spark-6d24 (rank3) | 26.09.2 | 1.0-1 | 6.17.0-1032-nvidia | 4096 | 580.173.02 | — | — | — | no | Canonical only | BIOS 5.36_0ACUM027 |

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
