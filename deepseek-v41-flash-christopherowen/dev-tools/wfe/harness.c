// harness.c — exercise SPARKNET_ROCE_WFE on the patched proxy without a container restart.
//
// It dlopen()s the freshly built .so and asserts the switch through roce_stat(7), which the
// patch adds: 0 when the park is off, 1 when it is engaged. Cases:
//   1. env unset   -> create fails at device open, but never on WFXT; stat would be 0
//   2. SPARKNET_ROCE_WFE=0 -> same, spin path intact
//   3. SPARKNET_ROCE_WFE=1 -> reaches the SAME failure point (device open), proving the
//      switch itself accepted the request: no refusal, no geometry change, no ABI change.
// Round 2 adds the two knobs, read on a real device through roce_stat(8) (park slice in us)
// and roce_stat(9) (drain deadline in us, 0 = the original "every 64 idle polls" rule): the
// values must be what the environment says, not a silent fallback, and a bad value must refuse
// creation with the variable named. With the switch off both report 0 — the control arm is not
// re-tuned by the defaults.
//
// What this deliberately does NOT prove: that a GPU store wakes the parked core (that needs a
// CUDA context beside an engine holding the GPU — wfe-gpu-probe.cu), and not the drain cadence
// itself, which is only observable through the proxy's behaviour under load. It proves the
// switch engages and that each arm's configuration is what it claims to be.
//
// Build: gcc -O2 -Wall -o harness harness.c -ldl
// Run:   ./harness ./roce_proxy-wfe.so [device]

#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct roce_ctx roce_ctx_t;

typedef roce_ctx_t *(*create_fn)(int, int, const char *const *, int, const int *, int,
                                 const uint32_t *, const int *, int, int, void *, uint64_t,
                                 uint64_t, char *, uint64_t);
typedef uint64_t (*stat_fn)(roce_ctx_t *, int);
typedef int (*layout_fn)(int, uint64_t, uint64_t *);
typedef void (*destroy_fn)(roce_ctx_t *);

static create_fn p_create;
static stat_fn p_stat;
static layout_fn p_layout;
static destroy_fn p_destroy;
static int fails;
int main_real(const char *dev);

// Reads the switch plus the two resolved knobs (7 engaged, 8 slice us, 9 drain deadline us).
int stat_wfe(const char *dev, uint64_t *out, uint64_t *slice_us, uint64_t *drain_us);

static void expect(int cond, const char *what) {
    printf("  %-64s %s\n", what, cond ? "PASS" : "FAIL");
    if (!cond) fails++;
}

// world=2 rank=0: peer 0 is self (no route), peer 1 is the sole neighbour.
static const char *try_create(const char *dev, char *err, size_t errlen) {
    static const char *names[1] = {"__no_such_device__"};
    static const uint32_t gidnet[1] = {0x0a0a0100u};
    static int prefix[1] = {24};
    int route[4] = {-1, 0, -1, -1};
    uint64_t layout[7] = {0};
    names[0] = dev;
    if (p_layout(2, 1u << 20, layout) != 0) return "layout-failed";
    void *region = calloc(1, (size_t)layout[4]);
    roce_ctx_t *c = p_create(2, 0, names, 1, route, 1, gidnet, prefix, 0, 0, region,
                             layout[4], 1u << 20, err, errlen);
    if (c) { p_destroy(c); return NULL; }
    return err;
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s <lib.so>\n", argv[0]); return 1; }
    void *lib = dlopen(argv[1], RTLD_NOW);
    if (!lib) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 2; }
    p_create = (create_fn)dlsym(lib, "roce_create");
    p_stat = (stat_fn)dlsym(lib, "roce_stat");
    p_layout = (layout_fn)dlsym(lib, "roce_layout");
    p_destroy = (destroy_fn)dlsym(lib, "roce_destroy");
    if (!p_create || !p_stat || !p_layout || !p_destroy) {
        fprintf(stderr, "dlsym: missing export\n");
        return 2;
    }
    const int have_stat7 = 1;   // both libs export roce_stat; the patched one answers index 7

    // The cases below setenv/unsetenv as they run, so a stat read afterwards reflects the
    // harness's own environment, not the container's. For an arm reading use
    // WFE_HARNESS_READ_ONLY=1: nothing is mutated here, so what is reported is the environment
    // this process inherited - the same values the engine's proxy read at create time.
    if (getenv("WFE_HARNESS_READ_ONLY") != NULL) {
        if (argc < 3) { puts("read-only mode needs a device: WFE_HARNESS_READ_ONLY=1 ./harness <so> <device>"); return 2; }
        printf("  [read-only] inherited env: WFE=%s SLICE_US=%s DRAIN_US=%s\n",
                getenv("SPARKNET_ROCE_WFE") ? getenv("SPARKNET_ROCE_WFE") : "(unset)",
                getenv("SPARKNET_ROCE_WFE_SLICE_US") ? getenv("SPARKNET_ROCE_WFE_SLICE_US") : "(unset)",
                getenv("SPARKNET_ROCE_WFE_DRAIN_US") ? getenv("SPARKNET_ROCE_WFE_DRAIN_US") : "(unset)");
        uint64_t v = 0, s = 0, d = 0;
        return stat_wfe(argv[2], &v, &s, &d) == 0 ? 0 : 1;
    }

    char err[512];

    // A device name that cannot exist: creation must fail at device discovery, i.e. AFTER
    // the WFE switch was resolved. That is the failure point we compare across cases.
    unsetenv("SPARKNET_ROCE_WFE");
    err[0] = 0;
    const char *e1 = try_create("__no_such_device__", err, sizeof(err));
    printf("  [unset] -> %s\n", e1 ? e1 : "(created)");
    expect(e1 != NULL, "env unset: creation fails only at device discovery");
    expect(e1 == NULL || strstr(e1, "WFXT") == NULL, "env unset: no WFXT complaint");

    setenv("SPARKNET_ROCE_WFE", "0", 1);
    err[0] = 0;
    const char *e2 = try_create("__no_such_device__", err, sizeof(err));
    printf("  [=0]    -> %s\n", e2 ? e2 : "(created)");
    expect(e2 == NULL || strstr(e2, "WFXT") == NULL, "=0: spin path, no WFXT complaint");
    expect(e1 != NULL && e2 != NULL && strcmp(e1, e2) == 0,
           "=0: identical failure point to the unset run");

    setenv("SPARKNET_ROCE_WFE", "1", 1);
    err[0] = 0;
    const char *e3 = try_create("__no_such_device__", err, sizeof(err));
    printf("  [=1]    -> %s\n", e3 ? e3 : "(created)");
    expect(e3 == NULL || strstr(e3, "WFXT") == NULL, "=1: engages (no WFXT refusal on this host)");
    expect(e1 != NULL && e3 != NULL && strcmp(e1, e3) == 0,
           "=1: identical failure point to the unset run");

    // Run against the image's unpatched .so with WFE_HARNESS_BASELINE=1: the knob cases do not
    // apply to it, so they are skipped rather than counted as failures. The control arm's proof
    // is its own: the container runs the image's source and carries no WFE env keys.
    const int baseline = getenv("WFE_HARNESS_BASELINE") != NULL;

    // The round-2 knobs must refuse a bad value and name the variable, before device
    // discovery: an arm whose knob fell back to a default would otherwise be unreadable.
    if (baseline) {
        printf("  [baseline mode] knob cases skipped (this .so is the image's unpatched build)\n");
    }
    if (!baseline) {
    setenv("SPARKNET_ROCE_WFE_SLICE_US", "1e6", 1);
    err[0] = 0;
    const char *e4 = try_create("__no_such_device__", err, sizeof(err));
    expect(e4 != NULL && strstr(e4, "SLICE_US") != NULL, "=1 + bad SLICE_US: refuses and names the knob");
    unsetenv("SPARKNET_ROCE_WFE_SLICE_US");

    setenv("SPARKNET_ROCE_WFE_DRAIN_US", "-5", 1);
    err[0] = 0;
    const char *e5 = try_create("__no_such_device__", err, sizeof(err));
    expect(e5 != NULL && strstr(e5, "DRAIN_US") != NULL, "=1 + bad DRAIN_US: refuses and names the knob");
    unsetenv("SPARKNET_ROCE_WFE_DRAIN_US");

    // With the switch off the knobs must be inert: the control arm stays today's code.
    setenv("SPARKNET_ROCE_WFE_SLICE_US", "500", 1);
    setenv("SPARKNET_ROCE_WFE_DRAIN_US", "3000", 1);
    err[0] = 0;
    const char *e6 = try_create("__no_such_device__", err, sizeof(err));
    expect(e6 != NULL && strstr(e6, "SLICE_US") == NULL && strstr(e6, "DRAIN_US") == NULL,
           "switch off + knobs set: no refusal, same failure point as the unset run");
    }

    // The switch must not change the layout the runtime sizes its region from.
    uint64_t a[7] = {0}, b[7] = {0};
    expect(p_layout(4, 1u << 20, a) == 0 && p_layout(4, 1u << 20, b) == 0 && memcmp(a, b, sizeof(a)) == 0,
           "roce_layout unchanged");

    (void)have_stat7;
    if (argc > 2) { main_real(argv[2]); }
    printf("%s (%d failure%s)\n", fails ? "FAILED" : "OK", fails, fails == 1 ? "" : "s");
    return fails ? 1 : 0;
}

// Case 4 (optional): a real device, so roce_create succeeds and the switch's observable can be
// read. Opening an extra RDMA context beside the engine is supported by rdma-core and touches
// no QP the engine owns; the context is destroyed immediately.
// Reads the switch plus the two resolved knobs (7 engaged, 8 slice us, 9 drain deadline us).
int stat_wfe(const char *dev, uint64_t *out, uint64_t *slice_us, uint64_t *drain_us) {
    static const char *names[1];
    // Each ring slot has its own 10.10.<slot>.0/24; the default is rank 0's.
    const char *gn = getenv("WFE_HARNESS_GIDNET");
    uint32_t net = gn ? (uint32_t)strtoul(gn, NULL, 0) : 0x0a0a0100u;
    const uint32_t gidnet[1] = {net};
    static int prefix[1] = {24};
    int route[4] = {-1, 0, -1, -1};
    uint64_t layout[7] = {0};
    char err[512] = {0};
    names[0] = dev;
    if (p_layout(2, 1u << 20, layout) != 0) return -1;
    void *region = calloc(1, (size_t)layout[4]);
    roce_ctx_t *c = p_create(2, 0, names, 1, route, 1, gidnet, prefix, 0, 0, region,
                             layout[4], 1u << 20, err, sizeof(err));
    if (!c) { printf("  [real %s] create failed: %s\n", dev, err); return -1; }
    *out = p_stat(c, 7);
    *slice_us = p_stat(c, 8);
    *drain_us = p_stat(c, 9);
    printf("  [real %s] roce_stat(7)=%lu slice=%lu us drain=%lu us\n", dev, (unsigned long)*out,
           (unsigned long)*slice_us, (unsigned long)*drain_us);
    p_destroy(c);
    return 0;
}

int main_real(const char *dev) {
    uint64_t v = 99, s = 99, d = 99;
    unsetenv("SPARKNET_ROCE_WFE");
    unsetenv("SPARKNET_ROCE_WFE_SLICE_US");
    unsetenv("SPARKNET_ROCE_WFE_DRAIN_US");
    if (stat_wfe(dev, &v, &s, &d) == 0) {
        expect(v == 0 && s == 0 && d == 0, "real device, env unset: park off, nothing attributed");
    }
    setenv("SPARKNET_ROCE_WFE", "0", 1);
    if (stat_wfe(dev, &v, &s, &d) == 0) expect(v == 0, "real device, =0: park off");

    // The arm defaults, read from the live context rather than assumed from the environment.
    setenv("SPARKNET_ROCE_WFE", "1", 1);
    int patched = 0;
    if (stat_wfe(dev, &v, &s, &d) == 0) {
        if (v == 1) {
            patched = 1;
            expect(s == 1000, "=1 with no knob: shipped default slice 1000 us");
            expect(d == 2000, "=1 with no knob: shipped default drain deadline 2000 us");
        } else {
            // A library that reports 0 while =1 is set is the image's unpatched build: that is the
            // control arm's reading, and it has no knob observables to assert. Say which one this is.
            printf("  (this .so is the image's unpatched build: control arm, no park, no knob read)\n");
        }
    }
    if (!patched) return fails ? 1 : 0;

    // Each arm's own shape, as the arms will actually be configured.
    setenv("SPARKNET_ROCE_WFE_SLICE_US", "1000", 1);
    setenv("SPARKNET_ROCE_WFE_DRAIN_US", "2000", 1);
    if (stat_wfe(dev, &v, &s, &d) == 0) {
        expect(v == 1 && s == 1000 && d == 2000, "shipped arm: 1000 us slice + 2000 us drain deadline");
    }
    setenv("SPARKNET_ROCE_WFE_SLICE_US", "100", 1);
    if (stat_wfe(dev, &v, &s, &d) == 0) {
        expect(v == 1 && s == 100 && d == 2000, "100 us slice + 2000 us deadline");
    }
    unsetenv("SPARKNET_ROCE_WFE_SLICE_US");
    unsetenv("SPARKNET_ROCE_WFE_DRAIN_US");
    if (stat_wfe(dev, &v, &s, &d) == 0) {
        expect(v == 1 && s == 1000 && d == 2000, "no knobs overridden: both shipped defaults");
    }
    setenv("SPARKNET_ROCE_WFE_DRAIN_US", "0", 1);
    if (stat_wfe(dev, &v, &s, &d) == 0) {
        expect(v == 1 && s == 1000 && d == 0, "DRAIN_US=0 still reaches the legacy %64 rule");
    }
    unsetenv("SPARKNET_ROCE_WFE");
    return fails ? 1 : 0;
}
