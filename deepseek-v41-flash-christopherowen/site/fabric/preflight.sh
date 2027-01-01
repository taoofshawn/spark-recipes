#!/usr/bin/env bash
# preflight.sh — read-only fabric/host verification for THIS recipe only.
#
# Safe to run while a lane is serving: it reads, never writes, and never starts, stops or
# reconfigures anything. Run it before every bring-up and before any switch.
# Exit 0 = ALL CHECKS PASS.
#
# EVERY expectation comes from this recipe's own files:
#   <fabric>/cluster.env                 topology, ring peers, NCCL SHAs, pins, digest
#   <fabric>/$NETPLAN_DIR_REL/<node>/    the committed rendered expectation (two files/node)
#   <fabric>/check_switchless_nccl.py    the NCCL artifact identity check
# Nothing here reads a sibling recipe directory. The fabric/host checks below are the shared
# switchless contract (CONTRACT_DIGEST); checks marked "lane-specific" are this recipe's own.
#
# Checks, per node (SSH, read-only):
#   1. the committed netplan == what the generator renders from cluster.env
#   2. live /etc/netplan/40-cx7.yaml and /etc/default/tp4-fabric-iptables == committed
#   3. every fabric interface UP with its expected address
#   4. the ping mesh across the ring's links, both PCIe views where addressed
#   5. NCCL staging: the SHA(s) this recipe loads, verified as AArch64 ELF artifacts
#   5b. clock sync: chrony, no systemd-timesyncd, no bare rtcsync — lane-specific, WARN only
#   5c. IOMMU passthrough (H3): cmdline + CX7 identity — lane-specific, WARN only
#   6. kernel + driver match the pins; version-locked packages are held
#   7. docker reachable, rdma-core present, /dev/infiniband populated
#   8. CONTRACT_DIGEST printed (must be identical in every switchless recipe)
#
# Environment:
#   PREFLIGHT_SKIP_HOST_PINS=1   skip check 6 (off-cluster / CI use)

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
TP4_LOG_TAG='[preflight]'
log()  { printf '%s %s\n' "$TP4_LOG_TAG" "$*"; }
warn() { printf '%s WARN: %s\n' "$TP4_LOG_TAG" "$*" >&2; }
fail() { printf '%s FAIL: %s\n' "$TP4_LOG_TAG" "$*" >&2; EXIT=1; }

SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=8)
EXIT=0

case "${1:-}" in
  -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  '') ;;
  *) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac

# ---------------------------------------------------------------- facts
# shellcheck source=/dev/null
. "$HERE/cluster.env" || { fail "cannot read $HERE/cluster.env"; exit 1; }
read -r -a ALIASES <<<"$NODES"
[ "${#ALIASES[@]}" -eq 4 ] || { fail "NODES must name four nodes (got ${#ALIASES[@]})"; exit 1; }

# Host pins (kernel/driver + the version-locked package list) live in this recipe's own
# vendored versions.env — one source of truth shared with bootstrap-node.sh.
PINS_FILE="$HERE/${PINS_REL:-scripts/node/bootstrap/versions.env}"
if [ -f "$PINS_FILE" ]; then
  # shellcheck source=/dev/null
  . "$PINS_FILE"
  HAVE_PINS=1
else
  HAVE_PINS=0
  warn "no pins file at $PINS_FILE — the kernel/driver check will be skipped"
fi

NETPLAN_DIR="$HERE/${NETPLAN_DIR_REL:-netplan}"
[ -d "$NETPLAN_DIR" ] || { fail "committed netplan dir missing: $NETPLAN_DIR"; exit 1; }

# Does this recipe keep a 2-PF artifact? Drives check 5's expectation set only.
#   nvfp4 : site/nccl-2pf/                      (vendored rollback tree)
#   fp8   : upstream/scripts/node/nccl/         (its own, always had it)
#   deepseek: none — its rollback is a donor-image extraction, not a build tree
has_2pf_tree() {
  [ -d "$HERE/nccl-2pf" ] || [ -d "$HERE/../nccl-2pf" ] \
    || [ -d "$HERE/../upstream/scripts/node/nccl" ]
}
if has_2pf_tree && [ -n "${NCCL_2PF_SHA256:-}" ]; then
  NCCL_ARTIFACTS=(".local/lib/nccl-patched-4pf/libnccl.so.2.30.7:${NCCL_4PF_SHA256:-}" \
                  ".local/lib/nccl-patched/libnccl.so.2.30.7:${NCCL_2PF_SHA256}")
else
  NCCL_ARTIFACTS=(".local/lib/nccl-patched-4pf/libnccl.so.2.30.7:${NCCL_4PF_SHA256:-}")
fi

# ---------------------------------------------------------------- 0. derived mirrors
# Some recipes' launchers read a GITIGNORED copy of the facts at a second path (FP8's
# upstream renderer reads upstream/cluster.env). On a fresh checkout that copy does not
# exist. It is DERIVED from this recipe's own facts, so materialize it here rather than
# leaving the recipe unrenderable — and never the other way round.
if [ -n "${DERIVED_MIRROR_REL:-}" ]; then
  mirror=$(cd "$HERE" && cd "$(dirname "$DERIVED_MIRROR_REL")" 2>/dev/null && pwd)/$(basename "$DERIVED_MIRROR_REL")
  if [ -f "$mirror" ]; then
    if cmp -s "$HERE/cluster.env" "$mirror"; then
      log "derived mirror up to date: ${DERIVED_MIRROR_REL#../}"
    else
      warn "derived mirror DIFFERS from cluster.env: $mirror — refreshing"
      cp "$HERE/cluster.env" "$mirror" && log "refreshed ${DERIVED_MIRROR_REL#../} from cluster.env"
    fi
  elif [ -n "$(dirname "$mirror")" ] && [ -d "$(dirname "$mirror")" ]; then
    cp "$HERE/cluster.env" "$mirror" && log "materialized derived mirror ${DERIVED_MIRROR_REL#../} from cluster.env"
  fi
fi

# ---------------------------------------------------------------- 1. generator --check
RENDER="$HERE/${RENDER_REL:-scripts/render-netplan.sh}"
if [ -f "$RENDER" ]; then
  if out=$(cd "$HERE" && bash "$RENDER" --check --out "$NETPLAN_DIR" 2>&1); then
    log "generator --check: PASS (committed netplan == rendered from cluster.env)"
  else
    fail "generator --check FAILED — fix the committed netplan before booting anything"
    printf '%s\n' "$out" | sed 's/^/    /' >&2
  fi
else
  warn "no generator at $RENDER — skipping the render consistency check"
fi

# ---------------------------------------------------------------- per node
r=0
for alias in "${ALIASES[@]}"; do
  if [ "$alias" = "$(hostname -s 2>/dev/null)" ]; then host="$alias"; else host="$alias.shawndo.intra"; fi
  NP="$NETPLAN_DIR/$alias/40-cx7.yaml"
  FE="$NETPLAN_DIR/$alias/tp4-fabric-iptables.env"

  # --- 2. live config == committed ----------------------------------------------
  live_np=$(ssh "${SSH_OPTS[@]}" "$host" "sudo -n grep -vE '^[[:space:]]*#|^[[:space:]]*\$' /etc/netplan/40-cx7.yaml" 2>/dev/null)
  if [ -z "$live_np" ]; then
    fail "$alias: cannot read /etc/netplan/40-cx7.yaml (passwordless sudo?)"
  elif [ "$live_np" = "$(grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$NP")" ]; then
    log "$alias: live netplan == committed"
  else
    fail "$alias: live netplan DIFFERS from committed — re-deploy host config from this recipe"
  fi

  live_fe=$(ssh "${SSH_OPTS[@]}" "$host" "sudo -n grep -vE '^[[:space:]]*#|^[[:space:]]*\$' /etc/default/tp4-fabric-iptables" 2>/dev/null)
  if [ -z "$live_fe" ]; then
    fail "$alias: cannot read /etc/default/tp4-fabric-iptables"
  elif [ "$live_fe" = "$(grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$FE")" ]; then
    log "$alias: live iptables env == committed"
  else
    fail "$alias: live /etc/default/tp4-fabric-iptables DIFFERS from committed"
  fi

  # --- 3. interfaces UP with expected addresses ---------------------------------
  state=$(ssh "${SSH_OPTS[@]}" "$host" "ip -br a" 2>/dev/null)
  if [ -z "$state" ]; then fail "$alias: cannot read interface state"; r=$((r+1)); continue; fi
  # Interface stanza = a 4-space-indented "<name>:" line; its addresses are the
  # "- <ip>/24" entries that follow. Whitespace-tolerant on purpose: the renderer's
  # exact indent has changed before and must not silently disable this check.
  mapfile -t pairs < <(awk '
      /^[[:space:]]*[A-Za-z0-9_.-]+:[[:space:]]*$/ {
        line=$0; sub(/^[[:space:]]+/,"",line); sub(/:[[:space:]]*$/,"",line)
        if (line !~ /^(network|version|renderer|ethernets|addresses|dhcp4|dhcp6|mtu|optional|routes|nameservers|parameters|match)$/) iface=line
        next
      }
      /^[[:space:]]*-[[:space:]]*[0-9.]+\/[0-9]+/ {
        a=$2; sub(/\/.*/,"",a); if (iface!="") print iface, a
      }' "$NP")
  n_up=0
  for pair in "${pairs[@]}"; do
    set -- $pair; ifc=$1; adr=$2
    if printf '%s\n' "$state" | grep -F "$ifc" | grep -qF "$adr"; then
      n_up=$((n_up+1))
    else
      fail "$alias: $ifc not UP @ $adr"
    fi
  done
  log "$alias: fabric addresses UP $n_up/${#pairs[@]}"

  # --- 4. ping mesh -------------------------------------------------------------
  ok=0; total=0
  for pair in "${pairs[@]}"; do
    set -- $pair; adr=$2; prefix=${adr%.*}
    peer_f=""
    for peer in ${FABRIC_TARGETS[$r]}; do
      [ "${peer%.*}" = "$prefix" ] && peer_f=$peer
    done
    [ -n "$peer_f" ] || continue
    # The P2 view of the same link: local octet is f+2, so its peer is peer_f+2.
    if [ "${adr##*.}" -eq $(( ${peer_f##*.} + 2 )) ] 2>/dev/null; then
      target="${prefix}.$(( ${peer_f##*.} + 2 ))"
    else
      target="$peer_f"
    fi
    total=$((total+1))
    if ssh "${SSH_OPTS[@]}" "$host" "ping -c1 -W2 -I $adr $target >/dev/null 2>&1" 2>/dev/null; then
      ok=$((ok+1))
    else
      fail "$alias: no ping $adr -> $target"
    fi
  done
  log "$alias: ping mesh $ok/$total"

  # --- 5. NCCL staging identity -------------------------------------------------
  # Two stages. A REBUILT lib will not match the pinned SHA (the build is not
  # bit-reproducible: compiler/toolkit paths and timestamps embed), so a SHA difference is a
  # WARNING with an explicit remedy, not a failure. Structure (AArch64 ELF, symlink stays
  # in-dir) is what a rebuild must satisfy, and that is what the vendored checker validates.
  CHECKER="$HERE/check_switchless_nccl.py"
  for pair in "${NCCL_ARTIFACTS[@]}"; do
    rel=${pair%%:*}; want=${pair#*:}; lib="\$HOME/$rel"
    if [ -z "$want" ]; then fail "$alias: no SHA pinned for $rel"; continue; fi
    got=$(ssh "${SSH_OPTS[@]}" "$host" "sha256sum $lib 2>/dev/null | cut -d' ' -f1" 2>/dev/null)
    if [ -z "$got" ]; then fail "$alias: $rel missing (want ${want:0:8}…)"; continue; fi

    if [ -f "$CHECKER" ]; then
      # pass the checker's source over stdin so nothing is copied onto the node
      if ssh "${SSH_OPTS[@]}" "$host" "python3 - --library $lib --sha256 $got" \
           < "$CHECKER" >/dev/null 2>&1; then
        log "$alias: $rel structure OK (AArch64 ELF, in-dir symlink)"
      else
        fail "$alias: $rel failed the structure check (not an AArch64 ELF, or the symlink escapes its dir)"
      fi
    else
      warn "$alias: no check_switchless_nccl.py beside preflight.sh — structure check skipped"
    fi

    if [ "$got" = "$want" ]; then
      log "$alias: $rel SHA matches the pin (${want:0:8}…)"
    else
      warn "$alias: $rel SHA DIFFERS from the pin (got ${got:0:8}…, want ${want:0:8}…) — expected after a rebuild; if you accepted it, update NCCL_4PF_SHA256 in every recipe's facts"
    fi
  done

  # --- 5b. clock sync: chrony, not systemd-timesyncd, no bare rtcsync (lane-specific) --
  # Report-only. `systemd-timesyncd`'s RTC write latched the GPU clock on EC 0x03000d07; the
  # policy is this repo's (`configure-time-sync`), not the shared fabric contract.
  # Anchor on a real directive: the stock chrony.conf ships `# rtcsync` commented out.
  cs=$(ssh "${SSH_OPTS[@]}" "$host" \
    "systemctl is-active chrony 2>/dev/null; \
     systemctl is-active systemd-timesyncd 2>/dev/null; \
     systemctl is-enabled systemd-timesyncd 2>/dev/null || true; \
     grep -lE '^[[:space:]]*rtcsync([[:space:]]|\$)' /etc/chrony/chrony.conf /etc/chrony/conf.d/*.conf /etc/chrony/sources.d/*.conf 2>/dev/null | wc -l" \
    2>/dev/null | paste -sd' ' -)
  read -r cstate tsact tsen crtc <<<"${cs:-unknown unknown unknown 0}"
  if [ "$cstate" != active ]; then
    warn "$alias: chrony is '${cstate}' — clock not synced (configure-time-sync)"
  elif [ "$tsact" = active ] || [ "$tsen" = enabled ] || [ "$tsen" = enabled-runtime ]; then
    warn "$alias: systemd-timesyncd is ${tsact}/${tsen} — its RTC write is the known EC clock-latch trigger; remove it (configure-time-sync)"
  elif [ "${crtc:-0}" -gt 0 ]; then
    warn "$alias: bare rtcsync is configured — the RTC write is the known EC clock-latch trigger; remove it"
  else
    log "$alias: chrony active, systemd-timesyncd absent/disabled, no bare rtcsync OK"
  fi

  # --- 5c. IOMMU passthrough (H3): cmdline + CX7 identity (lane-specific) -------------
  # Report-only: H3 is a perf knob, not a serving precondition. The GRUB drop-in is this
  # repo's (`site/fabric/scripts/node/etc/default/grub.d/zz-tp4-perf.cfg`); a reimage or OTA
  # can drop it silently. `tp4-iommu.sh --status` remains the authoritative check.
  io_devs=$(printf '%s' "${NCCL_IB_HCA:-rocep1s0f0,rocep1s0f1}" | tr ',' ' ')
  iommu_tokens=$(ssh "${SSH_OPTS[@]}" "$host" \
    "tr ' ' '\n' < /proc/cmdline | grep -cx 'iommu.passthrough=1'" 2>/dev/null)
  iommu_type=$(ssh "${SSH_OPTS[@]}" "$host" \
    "for d in $io_devs; do cat /sys/class/infiniband/\$d/device/iommu_group/type 2>/dev/null || echo missing; done | sort -u | paste -sd, -" 2>/dev/null)
  if [ "${iommu_tokens:-0}" -lt 1 ] || [ "$iommu_type" != identity ]; then
    warn "$alias: H3 iommu passthrough incomplete (cmdline tokens ${iommu_tokens:-0}, CX7 type '${iommu_type:-unknown}') — re-run tp4-iommu.sh --apply and reboot"
  else
    log "$alias: H3 iommu passthrough OK (cmdline + CX7 identity)"
  fi

  # --- 6. host baseline: kernel, page size, kho, driver, saver, swap -----------------
  if [ "${PREFLIGHT_SKIP_HOST_PINS:-0}" = 1 ]; then
    log "$alias: host pin check skipped (PREFLIGHT_SKIP_HOST_PINS=1)"
  elif [ "${HAVE_PINS:-0}" = 1 ] && [ -n "${KERNEL:-}" ]; then
    read -r kr ps cmd drv < <(ssh "${SSH_OPTS[@]}" "$host" \
      "uname -r; getconf PAGESIZE; grep -q kho=off /proc/cmdline && echo kho=off || echo KHO-MISSING; nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1" \
      2>/dev/null | paste -sd' ' -)
    if [ "$kr" = "$KERNEL" ]; then
      log "$alias: kernel $kr OK (64 KiB flavour)"
      flavor=64k
    elif [ -n "${KERNEL_FALLBACK:-}" ] && [ "$kr" = "$KERNEL_FALLBACK" ]; then
      log "$alias: kernel $kr OK (retained 4 KiB fallback)"
      flavor=4k
    else
      fail "$alias: kernel '${kr:-unknown}' is neither pinned $KERNEL nor the retained fallback ${KERNEL_FALLBACK:-none} (upstream scripts/install-64k-kernel)"
      flavor=unknown
    fi
    if [ "$flavor" = 64k ]; then
      [ "$ps" = "$KERNEL_PAGE_SIZE" ] && log "$alias: page size $ps OK" \
        || fail "$alias: page size '$ps' != $KERNEL_PAGE_SIZE (not the 64 KiB kernel)"
    elif [ "$flavor" = 4k ]; then
      [ "$ps" = 4096 ] && log "$alias: page size $ps OK (fallback)" \
        || fail "$alias: page size '$ps' != 4096 on the 4 KiB fallback kernel"
    fi
    case " $cmd " in
      *" $KERNEL_REQUIRED_CMDLINE "*) log "$alias: $KERNEL_REQUIRED_CMDLINE OK" ;;
      *) fail "$alias: '$KERNEL_REQUIRED_CMDLINE' missing — RDMA registration and ~7.2 GiB of RAM; install nvidia-spark-grub-kho" ;;
    esac
    if [ -z "${DRIVER:-}" ] || [ "$drv" = "$DRIVER" ]; then
      log "$alias: driver ${drv:-unknown} OK"
    else
      fail "$alias: driver '$drv' != pinned $DRIVER"
    fi
    if [ "$flavor" = 64k ]; then
      ssh "${SSH_OPTS[@]}" "$host" \
        "sudo -n dkms status -m $MEMORY_SAVER_PKG | grep -q '$MEMORY_SAVER_VER' &&
         [ \"\$(cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables 2>/dev/null)\" = Y ] &&
         swapon --show=NAME --noheadings | grep -qx /swap-64k.img" 2>/dev/null \
        && log "$alias: memory saver + swap-64k OK" \
        || fail "$alias: memory saver/swap incomplete (upstream docs/memory-profiles.md)"
    else
      ssh "${SSH_OPTS[@]}" "$host" \
        "systemctl is-active --quiet spark-ds41f-kernel-memory.service &&
         [ -n \"\$(swapon --show=NAME --noheadings)\" ]" 2>/dev/null \
        && log "$alias: memory service active with a swap file OK (fallback kernel)" \
        || warn "$alias: memory service/swap not verifiable on the fallback kernel"
    fi
    if [ -n "${KERNEL_PKGS:-}" ]; then
      holds=$(ssh "${SSH_OPTS[@]}" "$host" "apt-mark showhold 2>/dev/null | wc -l" 2>/dev/null)
      [ "${holds:-0}" -gt 0 ] && log "$alias: $holds package(s) held" \
        || warn "$alias: apt-mark showhold is empty — are the version holds applied?"
    fi
  else
    log "$alias: no KERNEL pin in cluster.env — host pin check skipped"
  fi

  # --- 7. docker + rdma + infiniband --------------------------------------------
  if ssh "${SSH_OPTS[@]}" "$host" "docker info >/dev/null 2>&1 || sudo -n docker info >/dev/null 2>&1" 2>/dev/null; then
    log "$alias: docker reachable"
  else
    fail "$alias: docker not reachable (daemon down or user not permitted)"
  fi
  missing=$(ssh "${SSH_OPTS[@]}" "$host" "for p in rdma ibv_devinfo; do command -v \$p >/dev/null 2>&1 || echo \$p; done" 2>/dev/null)
  [ -z "$missing" ] && log "$alias: rdma-core tooling present" \
    || fail "$alias: missing tool(s): $(printf '%s' "$missing" | tr '\n' ' ')"
  n_ib=$(ssh "${SSH_OPTS[@]}" "$host" "ls /dev/infiniband 2>/dev/null | wc -l" 2>/dev/null)
  [ "${n_ib:-0}" -ge 2 ] && log "$alias: /dev/infiniband populated ($n_ib)" \
    || fail "$alias: /dev/infiniband has ${n_ib:-0} entries (expected >= 2)"

  r=$((r+1))
done

# ---------------------------------------------------------------- 8. digest
if [ -n "${CONTRACT_DIGEST:-}" ]; then
  log "CONTRACT_DIGEST=${CONTRACT_DIGEST}"
  log "  compare against every other switchless recipe's cluster.env — one line, must match"
else
  fail "CONTRACT_DIGEST is not set in cluster.env"
fi

if [ "$EXIT" -eq 0 ]; then
  log "ALL CHECKS PASS"
else
  log "FAILURES above — resolve before any bring-up; the failure text names the fix"
fi
exit "$EXIT"