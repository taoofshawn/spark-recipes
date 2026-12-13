# Review — `ansible-sparks` (host-side repo) after the 64 KiB / `tp4-ring` cut-over

- **Date:** 2026-12-12 (America/New_York)
- **Repository reviewed:** `http://gitea.shawndo.intra/sdrew/ansible-sparks`
- **Revision reviewed:** `main` = `445e045` (`host-recovery: management-plane policy without the splash drop-in`, 2026-11-29); only `main` exists
- **Companion document:** `REVIEW-20261212-recipe-64k-tp4ring.md` (recipe-side review)
- **Status:** review only. The repository was cloned read-only to a temporary directory; no playbook was run, the vault was not decrypted, and nothing was written to a host or pushed. The live host checks were read-only.

## 1. Verdict

`ansible-sparks` still correctly owns the two settings the recipe relies on for thermal/scheduling
policy — H1 `cpu-clocks.service` and H2 `nvidia-gpu-clocks.service` — and both are live and
boot-surviving on all four nodes (H1: governor `performance`, 3.0 GHz ceiling, `auto_select=0`;
H2: persistence enabled, `-lgc 250,2000` applied at boot by the journal). Its `host-recovery` policy
files are byte-identical to the recipe's vendored copies, and the inventory values match the installed
units.

But the repository has **not been touched since 2026-11-29, before the 64 KiB migration**, and the
migration has now broken its one cross-host gate: `/etc/dgx-release` on `spark-0f0b` and `spark-6d14`
carries two `DGX_OTA_VERSION` lines, and the `host-baseline` role's `from_json` parse fails on them.
The next playbook run aborts at `host-baseline`, before `host-recovery`, `headless`, `nvidia-gpu`
and `cpu-clocks` are applied. That is the one must-fix item in this repository.

Beyond that, the ownership boundary is sensible but not fully documented or covered: H3 (IOMMU) and
the kernel/swap/saver/fan policy are recipe-owned (the repo says so, the recipe README does not);
the management Wi-Fi link and the fixed management addresses are assumed by the recipe but not
provisioned by either repository; time sync has no owner-side check; and the `udisks2` mask
conflicts with firmware capsule staging. None of these blocks serving today; together they make a
"from zero" rebuild dependent on memory.

## 2. What the repository is responsible for

From `README.md`, `AGENTS.md`, `playbook.yml` and `inventory.yml`:

| role | responsibility | live on the four nodes |
|---|---|---|
| `ups` | NUT monitoring of the CyberPower UPS; master on `spark-6d14` (`nut-driver@spark-ups` + `nut-server`), other hosts `nut-monitor` netclients | configured; `SHUTDOWNCMD "/sbin/shutdown -h +0"` |
| `wifi` | Creates the `shawndo-dgx` Wi-Fi connection on `wlP9s9`, NM retry/powersave drop-ins, `wifi-watchdog` | **role commented off in `playbook.yml`** |
| `host-baseline` | timezone, journald `SystemMaxUse`, NVMe APST/coalescing, cross-host OTA/kernel/driver drift report | applied; parser now broken (A-1) |
| `host-recovery` | SBSA watchdog, SSH memory/OOM protection, sshd limits, management-health timer, Plymouth bound, `kernel.panic`/`panic_on_oops`, text console | applied; files match recipe |
| `headless` | `multi-user.target`, masks unused/telemetry services, removes desktop snaps | applied; includes `udisks2` mask (A-7) |
| `nvidia-gpu` | `nvidia-gpu-clocks` oneshot: persistence + `nvidia-smi -lgc`, `-rgc` on stop, retry | active on all four |
| `cpu-clocks` | `cpu-clocks` oneshot: clear `auto_select`, `cpupower` governor/ceiling, measured assert | active on all four |

Inventory tunables: `gpu_clock_min: 250`, `gpu_clock_max: 2000`, `cpu_profile: performance`,
`cpu_pcore_list: [5,6,7,8,9,15,16,17,18,19]`, `cpu_pcore_max_mhz: 3000`,
`cpu_pcore_stock_mhz: 3900`, `cpu_ecore_max_mhz: 2808`, `host_journald_max_use: 500M`,
`host_parity_strict: false`, UPS master `spark-6d14`.

The repo's own contract (README/AGENTS) explicitly leaves **kernel, swap, memory-saver and
fan-control policy to the recipe repo**, and requires reboot/container-stop work to live in
gitignored `handoffs/`. That boundary is correct and should be preserved.

## 3. What I verified

### 3.1 H1 / H2 are live and boot-surviving

- Installed `/etc/systemd/system/cpu-clocks.service` on `spark-0f0b` matches the role template
  rendered with the inventory values exactly (10 `auto_select` writes, `performance`,
  `-u 3000MHz`, `ExecStop` 3900/`auto_select=1`).
- Installed `/etc/systemd/system/nvidia-gpu-clocks.service` matches the template exactly
  (`-pm 1`, `-lgc 250,2000`, `-rgc`, `After=nvidia-persistenced.service`).
- Live H1: `cpu5/9/15/19` → governor `performance`, `scaling_max_freq=3000000`, `auto_select=0`.
- Live H2: persistence `Enabled`; `journalctl -u nvidia-gpu-clocks` shows
  `GPU clocks set to "(gpuClkMin 250, gpuClkMax 2000)"` at the 22:37 boot and `Finished`;
  `clocks.sm` reads 1969–1989 MHz, `clocks.max.sm` reads 3003 MHz — the hardware maximum, not a
  lock readback (the recipe's caveat is correct).
- All four nodes report the same H1/H2 state after the ~10 migration reboots and the AC power walk,
  which retires the "never survived a reboot" risk recorded on 2026-12-06.

### 3.2 Policy files match the recipe

`roles/host-recovery/files/` contains 8 files, and all 8 are SHA-256-identical to the recipe's
`upstream/host/recovery/` copies: `plymouth-quit-wait.service.conf`, `spark-management-health`,
`spark-management-health.service`, `spark-management-health.timer`, `ssh.service.conf`, `sshd.conf`,
`sysctl.conf`, `systemd-system.conf`. The recipe carries three additional files: `grub-console.cfg`
(needs `update-grub` + reboot, handled by the recipe's `scripts/host-recovery apply`, deliberately
omitted here), `README.md`, and `tailscaled.service.conf` (Tailscale access path, not a serving
dependency).

### 3.3 The migration changed the host state the repo reads

`/etc/dgx-release`:

| node | `DGX_OTA_VERSION` lines |
|---|---|
| `spark-0f0b` | `7.5.0`, `7.6.0` (duplicate key) |
| `spark-6d14` | `7.5.0`, `7.6.0` (duplicate key) |
| `spark-6d90` | `7.6.0` only |
| `spark-6d24` | `7.6.0` only |

The held package `dgx-spark-ota-update-meta` is `26.09.2` on all four; `26.09.3` is the candidate.
The `DGX_OTA_VERSION` field (7.6.0) and the OTA package version (26.09.2) are different version
schemes, which matters for A-1/A-12.

## 4. Ownership map — what the recipe assumes, and where it actually lives

| recipe assumption | actual owner | present? |
|---|---|---|
| H1 `cpu-clocks` | `ansible-sparks` | **yes**, live and boot-verified |
| H2 `nvidia-gpu-clocks` | `ansible-sparks` | **yes**, live and boot-verified |
| H3 `iommu.passthrough=1` | **recipe** (`zz-tp4-perf.cfg`, `tp4-iommu.sh`) | yes; recipe README misattributes it to ansible (A-5) |
| kernel `7.0.0-1019-nvidia-64k` + retained 4 KiB fallback + `kho=off` | recipe (`versions.env`, aligners, upstream installer) | yes |
| driver `580.178.04` + component holds | recipe (`driver-align-178.sh`, `hold-existing.sh`) | yes, 23 holds |
| swap `/swap-64k.img` + memory policy + saver | recipe (`configure-swap`, `install-memory-saver`) | yes; MOK enrolled |
| fan control | recipe + upstream module | **no** — EC `0x03000d07` refuses floor writes; `host.fan_control=false` is correct |
| time sync `chrony` without `rtcsync` | recipe (`configure-time-sync`) | applied 2026-12-11; **no gate** (A-6) |
| management Wi-Fi `wlP9s9` | `ansible-sparks` (`wifi` role) | **role disabled** (A-3) |
| fixed management IPs `10.69.43.170–173` | neither repo | **DHCP/reservation assumption** (A-4) |
| headless mode, journald bound, NVMe APST, host-recovery, UPS | `ansible-sparks` | yes |
| docker log rotation | recipe (`site/fabric/scripts/node/host/docker-log-rotation.sh`) | yes |
| kernel/driver pins, OTA-meta hold | recipe | yes; explain the boundary in the README (A-2) |

## 5. Findings

### A-1 [P0] `host-baseline` fails on two nodes: duplicate `DGX_OTA_VERSION` breaks `from_json`

**What the role does** (`roles/host-baseline/tasks/main.yml`):

```yaml
- name: Read this host's release, kernel and driver
  ansible.builtin.shell: |
    printf '{"ota":"%s","kernel":"%s","driver":"%s"}\n' \
      "$(sed -n 's/^DGX_OTA_VERSION="\(.*\)"$/\1/p' /etc/dgx-release)" \
      "$(uname -r)" \
      "$(cat /sys/module/nvidia/version)"
  args:
    executable: /bin/bash
  changed_when: false
  check_mode: false
  register: host_identity_raw

- name: Group the identity fields per host
  ansible.builtin.set_fact:
    host_identity: "{{ host_identity_raw.stdout | from_json }}"
```

After the DGX OS migration, `/etc/dgx-release` on `spark-0f0b` and `spark-6d14` ends with two
`DGX_OTA_VERSION` lines, so the `sed` emits two lines and the `printf` embeds a raw newline in the
JSON string. Reproduced read-only on both hosts:

```
$ sed -n 's/^DGX_OTA_VERSION="\(.*\)"$/\1/p' /etc/dgx-release
7.5.0
7.6.0
$ printf '{"ota":"%s"}\n' "$(sed -n '...' /etc/dgx-release)" | python3 -c 'import json,sys; json.load(sys.stdin)'
json.decoder.JSONDecodeError: Invalid control character at: line 1 column 14 (char 13)
```

Because the task has `check_mode: false`, this also fails under `--check`. `host-baseline` is the
third role in the play (`ups` → `host-baseline` → `host-recovery` → `headless` → `nvidia-gpu` →
`cpu-clocks`), so an aborted run leaves the later roles unapplied — on a reimage that includes the
CPU/GPU clock units.

**Why it matters:** this is exactly the gate that was supposed to catch cross-host drift, and the
migration both broke it and created the drift it would have reported. The duplicate lines are also
evidence that the OTA rewrites/appends `/etc/dgx-release` inconsistently across hosts.

**Fix (minimal):** take the last match.

```diff
-      "$(sed -n 's/^DGX_OTA_VERSION="\(.*\)"$/\1/p' /etc/dgx-release)" \
+      "$(sed -n 's/^DGX_OTA_VERSION="\(.*\)"$/\1/p' /etc/dgx-release | tail -1)" \
```

**Fix (better):** also report the OTA package version, which is what the recipe holds and which all
four hosts share (`26.09.2`), and keep both fields in the drift loop:

```diff
-    printf '{"ota":"%s","kernel":"%s","driver":"%s"}\n' \
+    printf '{"ota":"%s","ota_pkg":"%s","kernel":"%s","driver":"%s"}\n' \
       "$(sed -n 's/^DGX_OTA_VERSION="\(.*\)"$/\1/p' /etc/dgx-release | tail -1)" \
+      "$(dpkg-query -W -f='${Version}' dgx-spark-ota-update-meta 2>/dev/null)" \
       "$(uname -r)" \
       "$(cat /sys/module/nvidia/version)"
```

and extend the `loop: [ota, kernel, driver]` lists (report and drift) to `[ota, ota_pkg, kernel,
driver]`, with a `host_parity_strict` decision. Do not enforce the OTA package version from this
role unless the owner wants upgrade policy here; reporting is enough.

An alternative is to normalize `/etc/dgx-release` (remove the stale `7.5.0` line) on the two hosts,
but that file is OTA-managed; fixing the parser is the durable change.

### A-2 [P1] The repo has no 64 KiB / OTA / MOK awareness and no combined host bring-up order

The last commit is 2026-11-29, before the migration. The README/AGENTS boundary ("kernel, swap,
memory saver and fan-control policy belong to the recipe repo") is the right design, but:

- Nothing in `ansible-sparks` points a rebuilder at the recipe's `site/FROM-ZERO.md` or the run
  ledger. The recipe's `FROM-ZERO.md`, in turn, never mentions the ansible playbook. A from-zero
  operator has to know both documents exist.
- `host-baseline` still reports only OTA/kernel/driver; it does not (and should not) enforce the
  recipe pins, but it could report `dgx-spark-ota-update-meta`, the memory-saver DKMS state, and the
  MOK enrollment as informational fields so a drift report is one command.
- The repository has no note that the host moved from 6.17 to `7.0.0-1019-nvidia-64k`, that
  `kho=off` comes from `nvidia-spark-grub-kho`, or that the recipe holds 23 packages.

**Recommendation:** add a short "Host bring-up order" section to `README.md`: run the playbook
first (this repo), then the recipe's `site/FROM-ZERO.md` §1–§2 (kernel/driver/swap/saver), then the
fabric and serve stages; link the recipe docs and state the boundary in one table (the table in §4
above is a starting point). Keep `host-baseline` reporting-only.

### A-3 [P1] The `wifi` role is disabled, but the recipe's control plane depends on `wlP9s9`

`playbook.yml`:

```yaml
    # - wifi   # sparks run on wifi already; role left off intentionally
```

The role is complete (creates `shawndo-dgx` on `wlP9s9`, WPA-PSK from the vault,
`connection.auth-retries 10`, NM retry/powersave drop-ins, `wifi-watchdog`). The comment is true for
a running host, not for a reimaged one: a wipe loses the NetworkManager profile. The recipe's
`upstream/config/cluster.json` sets `GLOO_SOCKET_IFNAME`, `TP_SOCKET_IFNAME` and
`NCCL_SOCKET_IFNAME=wlP9s9`; without that link the lane cannot form its control plane.

**Recommendation:** either re-enable the role for reimage runs (it is safe to re-run; its
connection-activation task is intentionally non-idempotent), or add an explicit "restore the Wi-Fi
profile" step to the recipe's `FROM-ZERO.md` and to this repo's README. "Do not run `nmcli radio
wifi off`" is already correctly documented in `FROM-ZERO.md`.

### A-4 [P1] Fixed management addresses are assumed by the recipe but pinned by neither repo

`inventory.yml` names the hosts, and the `wifi` role uses DHCP (`nmcli` create without `ipv4.*`
settings). The recipe hardcodes `distributed.master_addr=10.69.43.170`, `MGMT_IPS=10.69.43.170–173`,
and the APIs at `:8000`/`:4000` on `.170`. Nothing in either repository guarantees those leases; it
is a DHCP reservation or an address plan on the AP that is not written down.

**Recommendation:** document the reservation (or set static `ipv4` in the Wi-Fi connection) and add
the addresses to the host-bring-up section. This is a silent single point of failure after a lease
change or a router reset.

### A-5 [P1] H3 (IOMMU) is not in this repo — the recipe README says it is

`ansible-sparks` contains no `iommu` code:

```
$ grep -Rni iommu .        # (no matches in tasks/templates/files)
```

H3 is implemented in the recipe by
`site/fabric/scripts/node/etc/default/grub.d/zz-tp4-perf.cfg` (installed by `deploy-host.sh`) and
managed by `site/fabric/scripts/node/host/tp4-iommu.sh` (`--apply/--revert/--status`). The recipe's
`README.md` lines 232–240 list H1/H2/H3 as "applied … by `ansible-sparks` … not in this repo", and
the recipe's H1 recommendation says to move the unit file into the recipe. Both should be corrected
there (recipe R-4); **do not add IOMMU to this repo**, or the two repos will fight over
`/etc/default/grub.d/`.

### A-6 [P1] Time sync has no owner-side check

The EC clock latch was traced to the kernel's RTC write; the recipe ran upstream's
`configure-time-sync` on all four nodes (chrony, `rtcsync` absent). Neither repository checks it
after an OTA or reimage: this repo does not manage chrony, and the recipe's `preflight.sh` does not
read it. A regression would only show up as the next ~500 MHz GPU latch.

**Recommendation:** add a read-only report/check for `chrony` active + no `rtcsync` (either in
`host-baseline`, as a warning, or in the recipe's preflight — the recipe is the better gate because
the setting is recipe-owned). Keep it reporting-only here if the ownership boundary is to stay clean.

### A-7 [P1] The `udisks2` mask conflicts with firmware capsule staging

`headless` masks `udisks2.service` (correct for a headless host, and the role comments that D-Bus
activation makes disable alone insufficient). The 2026-12-11 host-baseline run needed `udisks2`
unmasked to stage fwupd capsules, then re-masked before the flashing reboot. That procedure lives
only in the dev run ledger.

**Recommendation:** add a short README note ("firmware capsule staging: `systemctl unmask udisks2`
→ stage → re-mask before the flashing reboot"), or a documented tag/limit workflow. Do not change the
default mask.

### A-8 [P2] UPS shutdown is a hard `shutdown -h +0`, bypassing the lane's log capture

`roles/ups/templates/upsmon.conf.j2`:

```
SHUTDOWNCMD "/sbin/shutdown -h +0"
```

On `LOWBATT`/`SHUTDOWN` every node powers off immediately. The recipe's teardown rule requires
`bin/stop.sh` to capture the four engine logs before removing containers; a UPS event cannot honor
that, and the logs exist nowhere else.

**Recommendation:** record this as the accepted exception to the teardown rule (a power event is not
a lane stop), and if the owner wants log preservation, add an `upsmon` notify hook that runs a
lane-aware stop (this is a policy change, not a small fix). At minimum, document the exception in
both repositories.

### A-9 [P2] `host_parity_strict: false`, and the parity check has limited coverage

The inventory keeps drift non-fatal. After the migration all four hosts are uniform on kernel,
driver and OTA (`7.0.0-1019-nvidia-64k`, `580.178.04`, `26.09.2`), so strict mode is now defensible
— after A-1 is fixed. Note what it does **not** compare: CX7 firmware (now uniform at `28.50.1002`
by live readback, though the recipe's docs still say 6d90 is behind), MOK enrollment, the
memory-saver DKMS state, or the CPU/GPU clock services.

**Recommendation:** fix A-1, run `--check` on all four, then set `host_parity_strict: true` and keep
the recipe's preflight as the serving gate. Add the extra fields only if they can be read without
root on every host.

### A-10 [P2] The GPU-cap claim here and in the recipe disagree

`README.md` says: "2000 MHz trades ~1 % decode for ~40 W less wall power per pair versus uncapped.
The cap is an energy/power lever, not a thermal one." The recipe's H2 row says: "Only that the
setting is applied. There is no A/B against stock, so the cost is unknown."

One of these is stale. If the ~1 %/40 W figure has a receipt, cite it in both places and close H2;
if not, remove the claim from this README and keep H2 open.

### A-11 [P2] Host change history is not in the repository

`handoffs/` is gitignored by design ("Reboot- and container-stop items live in handoffs/"), so the
work orders and reboot windows behind the host state are not versioned. That is a deliberate
tradeoff, but it means the repo alone cannot answer "what changed on these hosts and when". The
commit messages (`445e045`, `a691063`, …) are the only durable history.

**Recommendation:** keep `handoffs/` ignored if that is the owner's preference, but add a dated
"Host change log" section to `README.md` (or a tracked `CHANGELOG.md`) with one line per applied
change and the date. Do not commit secrets, IPs beyond what is already documented, or vault material.

### A-12 [P2] OTA reporting uses the wrong field for the held artifact

`host-baseline` reports `DGX_OTA_VERSION` (currently `7.6.0`) but the recipe holds
`dgx-spark-ota-update-meta` (`26.09.2`). The two are different schemes; `26.09.3` is now the apt
candidate. Reporting only `DGX_OTA_VERSION` will not show that a host has drifted to `26.09.3`.

**Recommendation:** report both (A-1's better fix) and add "evaluate 26.09.3 later" to the host
watch list. Do not unhold it as part of a routine run.

## 6. Open items and recommended changes

| # | priority | change | verification |
|---|---|---|---|
| A-1 | **P0** | last-match `DGX_OTA_VERSION`, optionally add `ota_pkg`; extend the drift loops | `ansible-playbook --syntax-check`; `--check --diff --limit spark-0f0b` then all four; expect `host_identity` to parse and the report to print |
| A-2 | P1 | add a "Host bring-up order" section linking the recipe's `FROM-ZERO.md` and the §4 ownership table | doc review |
| A-3 | P1 | re-enable `wifi` for reimage runs, or add the Wi-Fi restore step to both repos | `--check --limit spark-0f0b`; on a scratch host, confirm `nmcli` connection `activated` |
| A-4 | P1 | document the DHCP reservations or set static `ipv4` in the Wi-Fi profile | `ip -br a` on all four after a reconnect; recipe `preflight.sh` ping mesh |
| A-5 | P1 | no change here; correct the recipe README (recipe R-4) | doc review |
| A-6 | P1 | add a chrony/`rtcsync` report or recipe preflight gate | read-only command on all four; recipe preflight |
| A-7 | P1 | README note for the `udisks2` unmask window | follow the 2026-12-11 procedure on one node in a maintenance window |
| A-8 | P2 | document the UPS exception, or add a lane-aware notify hook | policy review |
| A-9 | P2 | `host_parity_strict: true` after A-1; note the coverage limits | `--check` on all four, then a real run |
| A-10 | P2 | reconcile the GPU-cap claim with the recipe | one shared receipt |
| A-11 | P2 | tracked host change log (no secrets) | doc review |
| A-12 | P2 | report `dgx-spark-ota-update-meta` and watch `26.09.3` | `apt-cache policy` on all four |

## 7. Verification plan after the fixes

```bash
cd ansible-sparks

# 0. no host changes first
ansible-playbook -i inventory.yml playbook.yml --vault-password-file .vault-pass --syntax-check
ansible-playbook -i inventory.yml playbook.yml --vault-password-file .vault-pass \
  --check --diff --limit spark-0f0b.shawndo.intra

# 1. the parser fix must make host-baseline pass on the two duplicate-key hosts
ansible-playbook -i inventory.yml playbook.yml --vault-password-file .vault-pass \
  --check --diff --limit spark-0f0b.shawndo.intra,spark-6d14.shawndo.intra

# 2. full fleet, still read-only
ansible-playbook -i inventory.yml playbook.yml --vault-password-file .vault-pass --check --diff

# 3. owner-approved real run; capture before/after
systemctl is-active cpu-clocks nvidia-gpu-clocks chrony
cat /sys/devices/system/cpu/cpu5/cpufreq/{scaling_governor,scaling_max_freq,auto_select}
nvidia-smi --query-gpu=driver_version,persistence_mode,clocks.sm,clocks.max.sm --format=csv,noheader
journalctl -u nvidia-gpu-clocks -n 5 --no-pager

# 4. recipe side, read-only
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
bash site/fabric/preflight.sh
```

Do **not** unhold `dgx-spark-ota-update-meta` during verification; `26.09.3` is a separate,
owner-approved upgrade window.

## 8. Open questions for the owner

1. Should the `wifi` role be re-enabled for rebuild windows, or is the Wi-Fi restore expected to stay
   manual? If manual, it must go into the recipe's `FROM-ZERO.md`.
2. Are `10.69.43.170–173` DHCP reservations? If so, where are they recorded?
3. Who owns the `chrony`/`rtcsync` verification: this repo (report) or the recipe (gate)? The
   recommendation is the recipe gate, with a warning line here.
4. Is the GPU-cap ~1 %/40 W figure measured? If yes, where is the receipt?
5. Should `host_parity_strict` become true now that the fleet is uniform?
6. Is a lane-aware UPS shutdown hook wanted, or is the hard power-off the accepted policy?

## Appendix A — source index

- `README.md` — role table, CPU clock semantics, requirements, verification snippets, GPU claim.
- `AGENTS.md` — layout, conventions, gotchas, ownership boundary, "handoffs/ is gitignored".
- `playbook.yml` — `ups → host-baseline → host-recovery → headless → nvidia-gpu → cpu-clocks`;
  `wifi` commented off.
- `inventory.yml` — four hosts, UPS master `spark-6d14`, clock/profile/parity variables.
- `roles/host-baseline/tasks/main.yml` — the `DGX_OTA_VERSION` parser (A-1).
- `roles/host-baseline/tasks/nvme.yml` — APST 2000/60000 and coalescing.
- `roles/cpu-clocks/templates/cpu-clocks.service.j2` — H1 unit.
- `roles/nvidia-gpu/templates/nvidia-gpu-clocks.service.j2` — H2 unit.
- `roles/host-recovery/files/` — 8 files, hash-identical to the recipe's copies.
- `roles/headless/tasks/main.yml` — `udisks2`/`fwupd-refresh`/snapd mask list.
- `roles/ups/templates/upsmon.conf.j2` — `SHUTDOWNCMD`.
- `roles/wifi/` — complete role, disabled in the play.

## Appendix B — limits of this review

- The repository was cloned read-only at `445e045`; no playbook, `--check` run, or vault decryption
  was performed, because the vault password is not available here and a check run would still
  exercise the failing parse. The A-1 failure was reproduced by running the role's exact shell/JSON
  pipeline on the nodes.
- No host was modified. The live checks were read-only (`systemctl is-active`, `journalctl`,
  `nvidia-smi`, `/sys` reads, `mokutil --list-enrolled`, `dkms status`, `dpkg-query`, `apt-cache
  policy`).
- Host-recovery file comparison used SHA-256 prefixes on the cloned files versus the recipe's
  `upstream/host/recovery/`; all 8 matched.
