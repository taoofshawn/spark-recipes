import sys

src = open('_roce_proxy.orig.c', 'r', encoding='utf-8').read()

# 1) include sys/auxv.h for HWCAP2
old = '#include <sys/mman.h>\n'
assert src.count(old) == 1, 'include anchor'
src = src.replace(old, '#include <sys/auxv.h>\n#include <sys/mman.h>\n')

# 2) WFE helpers after ROCE_IDLE_SPINS
old = '#define ROCE_IDLE_SPINS 20000000\n'
assert src.count(old) == 1, 'idle-spins anchor'
new = old + '''
// SPARKNET_ROCE_WFE=1 replaces the doorbell spin with LDXR + WFET (Armv8.7 FEAT_WFxT,
// present on GB10: AT_HWCAP2 bit 31). The exclusive monitor is armed on ctrl[0]'s line,
// so a GPU store into the doorbell page wakes the core instead of the core polling it:
// measured on this unit, spin-like wake latency at a fraction of the wall power.
// Bounded: every WFET carries an absolute CNTVCT deadline of at most one 1 ms slice, so a
// missed wake costs at most a slice, and the loop re-reads the doorbell after every wake.
// The authoritative read stays an acquire load (LDXR only arms the monitor), so no memory
// ordering is weakened relative to the spin it replaces.
// Off by default: an A/B switch, not a validated default.
#ifndef HWCAP2_WFXT
#define HWCAP2_WFXT (1UL << 31)
#endif
// The park's two knobs. Both are read only when the park is engaged: with SPARKNET_ROCE_WFE
// off this loop is byte-for-byte the pre-patch code, so the off path is unchanged.
//   SPARKNET_ROCE_WFE_SLICE_US  park slice, us.
//   SPARKNET_ROCE_WFE_DRAIN_US  wall-clock CQ drain deadline, us; 0 keeps the original
//                               "every 64 idle polls" rule.
// Defaults are the measured winner of the 2026-11-29 six-arm A/B: slice 1000 us with the
// 2000 us drain deadline ("arm 4"), which cut the four-node active-load draw by 19.6 W
// (-5.1 %) against flanking controls that agreed to within 4.05 W, at no latency cost
// (per-point median deltas <= 1.8 %, all within the control-to-control spread). The 100 us
// slice alone measured -10.2 W and the two together -10.8 W, so the deadline is what earns
// the saving: it bounds idle exposure regardless of how the park slices, which also keeps
// fault-detection latency from depending on the slice.
#define ROCE_WFE_SLICE_US_DEFAULT 1000
#define ROCE_WFE_DRAIN_US_DEFAULT 2000

// A microsecond env value, or `dflt` when unset. Refuses anything else: an arm whose knob
// silently fell back to a default is exactly the failure this round exists to avoid, so the
// refusal is reported through the proxy's error string rather than resolved quietly.
static int parse_us_env(const char *name, const char *v, uint64_t dflt, uint64_t *out,
                        char *err, size_t err_len, int allow_zero) {
    if (v == NULL || v[0] == '\\0') {
        *out = dflt;
        return 0;
    }
    errno = 0;
    char *end = NULL;
    unsigned long long got = strtoull(v, &end, 10);
    if (v[0] == '-' || v[0] == '+' || errno != 0 || end == v || (end != NULL && end[0] != '\\0') ||
        got > 1000000ULL || (!allow_zero && got == 0)) {
        snprintf(err, err_len, "%s must be an integer in %s1..1000000 (got %s)", name,
                 allow_zero ? "0 or " : "", v);
        return -1;
    }
    *out = (uint64_t)got;
    return 0;
}

static inline uint64_t roce_cntvct(void) {
    uint64_t t;
    __asm__ volatile("isb\\n\\tmrs %0, cntvct_el0" : "=r"(t)::"memory");
    return t;
}

static inline uint64_t roce_cntfrq(void) {
    uint64_t f;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(f));
    return f;
}

static int roce_wfe_available(void) { return (getauxval(AT_HWCAP2) & HWCAP2_WFXT) != 0; }

// Park on *p until it may differ from `old`, an event arrives, or CNTVCT reaches `deadline`.
// Returns spuriously by design; the caller re-reads with acquire semantics.
static inline void roce_wait_change_u32(volatile uint32_t *p, uint32_t old, uint64_t deadline) {
    uint32_t tmp;
    __asm__ volatile("mov x9, %[dl]\\n\\t"
                     "sevl\\n\\t"
                     "wfe\\n\\t"                /* consume any stale event */
                     "ldxr %w[tmp], %[v]\\n\\t" /* arm the exclusive monitor on *p's line */
                     "eor %w[tmp], %w[tmp], %w[old]\\n\\t"
                     "cbnz %w[tmp], 1f\\n\\t"   /* already changed: do not sleep */
                     ".inst 0xd5031009\\n\\t"   /* wfet x9 */
                     "1:"
                     : [tmp] "=&r"(tmp), [v] "+Q"(*p)
                     : [old] "r"(old), [dl] "r"(deadline)
                     : "x9", "memory");
    (void)tmp;
}
'''
src = src.replace(old, new)

# 3) ctx fields
old = '    uint64_t trace_proxy_word;\n    char err[512];\n'
assert src.count(old) == 1, 'ctx anchor'
src = src.replace(old,
                  '    uint64_t trace_proxy_word;\n'
                  '    // SPARKNET_ROCE_WFE: park on the doorbell with LDXR+WFET instead of spinning.\n'
                  '    int wfe;            // 1 = engaged (requested and the CPU supports it)\n'
                  '    uint64_t wfe_slice; // CNTVCT ticks per WFET, from CNTFRQ\n'
                  '    uint64_t wfe_drain; // CNTVCT ticks between idle CQ drains; 0 = the %64 rule\n'
                  '    uint64_t wfe_slice_us;  // what the two env knobs actually resolved to\n'
                  '    uint64_t wfe_drain_us;\n'
                  '    char err[512];\n')

# 4) resolve the switch beside the existing env reads
old = ('    c->proxy_cpu_count = resolve_proxy_cpus(getenv("SPARKNET_ROCE_PROXY_CPU"), '
       'c->proxy_cpu_mask, err, err_len);\n')
assert src.count(old) == 1, 'env anchor'
new = old + '''    {
        const char *wfe = getenv("SPARKNET_ROCE_WFE");
        c->wfe = 0;
        c->wfe_slice = 0;
        if (wfe != NULL && wfe[0] != '\\0' && strcmp(wfe, "0") != 0) {
            if (!roce_wfe_available()) {
                // Refuse rather than execute WFET blind: without FEAT_WFxT there is no
                // architectural timeout and a park could hang the proxy thread.
                snprintf(err, err_len, "SPARKNET_ROCE_WFE requested but AT_HWCAP2 lacks WFXT");
                return NULL;
            }
            const uint64_t hz = roce_cntfrq();
            uint64_t slice_us = ROCE_WFE_SLICE_US_DEFAULT, drain_us = ROCE_WFE_DRAIN_US_DEFAULT;
            if (parse_us_env("SPARKNET_ROCE_WFE_SLICE_US", getenv("SPARKNET_ROCE_WFE_SLICE_US"),
                             ROCE_WFE_SLICE_US_DEFAULT, &slice_us, err, err_len, 0) != 0) {
                return NULL;
            }
            if (parse_us_env("SPARKNET_ROCE_WFE_DRAIN_US", getenv("SPARKNET_ROCE_WFE_DRAIN_US"),
                             ROCE_WFE_DRAIN_US_DEFAULT, &drain_us, err, err_len, 1) != 0) {
                return NULL;
            }
            c->wfe_slice_us = slice_us;
            c->wfe_drain_us = drain_us;
            c->wfe_slice = hz ? hz * slice_us / 1000000ULL : 1;
            if (c->wfe_slice == 0) {
                c->wfe_slice = 1;
            }
            c->wfe_drain = drain_us ? (hz ? hz * drain_us / 1000000ULL : 1) : 0;
            c->wfe = 1;
        }
    }
'''
src = src.replace(old, new)

# 5a) the drain deadline lives next to the idle counter it replaces
old = '''    uint64_t idle = 0;
    const struct timespec nap = {0, 20000};
'''
assert src.count(old) == 1, 'idle-init anchor'
new = old + '''    // 3b: drain on a wall-clock deadline when asked. 0 keeps the original "%64 idle polls"
    // rule, so an arm without the knob is the same code path as today.
    uint64_t next_drain = (c->wfe && c->wfe_drain) ? (roce_cntvct() + c->wfe_drain) : 0;
'''
src = src.replace(old, new)

# 5b) park on the doorbell, then the unchanged idle bookkeeping with the new drain rule
old = '''        uint32_t seq = __atomic_load_n(&ctrl[0], __ATOMIC_ACQUIRE);
        if (seq == c->last_seq) {
            idle++;
            if (idle % 64 == 0) {
                for (int h = 0; h < c->n_hca; h++) {
                    if (drain_cq(c, h) != 0) {
                        atomic_store(&c->failed, 1);
                        return NULL;
                    }
                }
            }
            if (idle >= ROCE_IDLE_SPINS) {
                nanosleep(&nap, NULL);
            }
            continue;
        }
'''
assert src.count(old) == 1, 'proxy_main anchor'
new = '''        uint32_t seq = __atomic_load_n(&ctrl[0], __ATOMIC_ACQUIRE);
        if (seq == c->last_seq && c->wfe) {
            // Same protocol, cheaper wait: park on the doorbell line until the GPU stores a
            // new sequence, in bounded slices, then re-read with acquire semantics. The
            // authoritative read stays an acquire load; LDXR only arms the monitor.
            roce_wait_change_u32(&ctrl[0], seq, roce_cntvct() + c->wfe_slice);
            seq = __atomic_load_n(&ctrl[0], __ATOMIC_ACQUIRE);
        }
        if (seq == c->last_seq) {
            idle++;
            int drain_now = 0;
            if (c->wfe && c->wfe_drain) {
                // 3b: fault-detection latency decoupled from the park's slice. `idle` keeps
                // only its original meaning here: the long-idle nap.
                const uint64_t now = roce_cntvct();
                if (now >= next_drain) {
                    drain_now = 1;
                    next_drain = now + c->wfe_drain;
                }
            } else {
                drain_now = (idle % 64 == 0);
            }
            if (drain_now) {
                for (int h = 0; h < c->n_hca; h++) {
                    if (drain_cq(c, h) != 0) {
                        atomic_store(&c->failed, 1);
                        return NULL;
                    }
                }
            }
            if (idle >= ROCE_IDLE_SPINS) {
                nanosleep(&nap, NULL);
            }
            continue;
        }
'''
src = src.replace(old, new)

# 6) an observable for the switch: roce_stat(7) reports whether the park is in effect
old = '''    case 6:
        return (uint64_t)c->proxy_cpu_observed_plus1;
    default:
'''
assert src.count(old) == 1, 'stat anchor'
new = '''    case 6:
        return (uint64_t)c->proxy_cpu_observed_plus1;
    case 7:
        // SPARKNET_ROCE_WFE actually engaged in this process: the one observable that
        // separates "the env var was read" from "the park is in effect". Surfaces in
        // stats() beside proxy_cpus; 0 without the variable, 0 when the CPU lacks WFXT
        // (which refuses creation rather than lying here).
        return c->wfe ? 1 : 0;
    case 8:
    case 9:
        // What the two round-2 knobs resolved to, read from the live context so an arm cannot
        // be reported as "the env var was set" when the value fell back to a default. Reported
        // only when the park is engaged: with the switch off these paths are today's code and
        // there is nothing to attribute. 0 here therefore means "not in effect", not "unset".
        return c->wfe ? (which == 8 ? c->wfe_slice_us : c->wfe_drain_us) : 0;
    default:
'''
src = src.replace(old, new)

open('_roce_proxy.wfe.c', 'w', encoding='utf-8', newline='\n').write(src)
print('wrote _roce_proxy.wfe.c')
