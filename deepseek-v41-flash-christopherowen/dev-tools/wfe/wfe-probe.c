// wfe-probe.c — is LDXR+WFET a viable wait on THIS unit, and what does it cost in CPU accounting?
//
// Instruction path from jetnet's gist (Stop spinning: wait for the GPU with WFE on DGX Spark),
// public domain. This build uses a CPU writer only. It establishes:
//   (a) FEAT_WFxT executes and is bounded,
//   (b) a coherent store from another core wakes an armed monitor with spin-like latency,
//   (c) the unarmed control and nanosleep for comparison,
//   (d) that /proc CPU accounting CANNOT tell WFE from spin — so watts and thermals, not
//       CPU%, are the only admissible metric for the real patch.
// The GPU-writer half needs a CUDA context and belongs in the switch window, never beside serving.
//
// Safe to run while the lane serves: the container is cpuset-pinned to the P-cores
// (5-9,15-19), so run the probe on E-cores (0-4,10-14).
//
// build: gcc -O2 -o wfe-probe wfe-probe.c -lpthread
// run:   ./wfe-probe <waiter_cpu> <writer_cpu> <iters>       e.g. 2 12 20000
// idle:  ./wfe-probe --idle <cpu>                            CPU accounting per wait method

#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/auxv.h>
#include <time.h>
#include <unistd.h>

#ifndef HWCAP2_WFXT
#define HWCAP2_WFXT (1UL << 31)
#endif

enum { M_SPIN = 0, M_WFE = 1, M_WFE_UNARMED = 2, M_SLEEP = 3 };
static const char *MNAME[] = {"spin", "LDXR+WFET", "WFET unarmed", "nanosleep 50us"};

static int wfe_available(void) { return (getauxval(AT_HWCAP2) & HWCAP2_WFXT) != 0; }

static inline uint64_t cntvct(void) {
    uint64_t t;
    __asm__ volatile("isb\n\tmrs %0, cntvct_el0" : "=r"(t)::"memory");
    return t;
}
static inline uint64_t cntfrq(void) {
    uint64_t f;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(f));
    return f;
}

// Park until *p may have changed from `old`, an event arrives, or CNTVCT >= deadline.
// Returns spuriously by design; the caller re-reads. Requires wfe_available().
static inline void wait_change_u32(volatile uint32_t *p, uint32_t old, uint64_t deadline) {
    uint32_t tmp;
    __asm__ volatile("mov x9, %[dl]\n\t"
                     "sevl\n\t"
                     "wfe\n\t"                  /* consume any stale event */
                     "ldxr %w[tmp], %[v]\n\t"   /* arm the exclusive monitor on *p's line */
                     "eor %w[tmp], %w[tmp], %w[old]\n\t"
                     "cbnz %w[tmp], 1f\n\t"     /* already changed: do not sleep */
                     ".inst 0xd5031009\n\t"     /* wfet x9 */
                     "1:"
                     : [tmp] "=&r"(tmp), [v] "+Q"(*p)
                     : [old] "r"(old), [dl] "r"(deadline)
                     : "x9", "memory");
    (void)tmp;
}

// Control with no exclusive monitor armed: no store can wake it. The SEVL/WFE pair
// drains any pending event (otherwise WFET returns immediately and the control is a
// spin), then WFET sleeps to the deadline or an interrupt/event-stream tick.
static inline void wfe_unarmed(uint64_t deadline) {
    __asm__ volatile("sevl\n\t"
                     "wfe\n\t"                  /* drain a pending event first */
                     "mov x9, %[dl]\n\t"
                     ".inst 0xd5031009\n\t" /* wfet x9 */
                     :
                     : [dl] "r"(deadline)
                     : "x9", "memory");
}

static void pin(int cpu) {
    cpu_set_t s;
    CPU_ZERO(&s);
    CPU_SET(cpu, &s);
    if (sched_setaffinity(0, sizeof(s), &s) != 0) { perror("sched_setaffinity"); exit(2); }
}

// ---- latency: writer thread stores, waiter thread observes ------------------------------
static volatile uint32_t flag;
static volatile uint64_t store_ts;
static atomic_int armed, observed;   /* both carry the iteration number */
static int g_mode, g_iters, g_writer_cpu;
static uint64_t g_delay_ns = 200000;

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static void *waiter_fn(void *arg) {
    (void)arg;
    const uint64_t hz = cntfrq();
    const uint64_t slice = hz / 1000;
    const struct timespec nap = {0, 50000};
    uint64_t *lat = calloc((size_t)g_iters, sizeof(*lat));
    for (int i = 1; i <= g_iters; i++) {
        atomic_store_explicit(&armed, i, memory_order_release);
        if (g_mode == M_SPIN) {
            while (__atomic_load_n(&flag, __ATOMIC_ACQUIRE) != (uint32_t)i) { }
        } else if (g_mode == M_WFE) {
            uint32_t v;
            while ((v = __atomic_load_n(&flag, __ATOMIC_ACQUIRE)) != (uint32_t)i)
                wait_change_u32(&flag, v, cntvct() + slice);
        } else if (g_mode == M_WFE_UNARMED) {
            while (__atomic_load_n(&flag, __ATOMIC_ACQUIRE) != (uint32_t)i)
                wfe_unarmed(cntvct() + slice);
        } else {
            while (__atomic_load_n(&flag, __ATOMIC_ACQUIRE) != (uint32_t)i) nanosleep(&nap, NULL);
        }
        uint64_t t = cntvct(), s = store_ts;
        lat[i - 1] = t > s ? t - s : 0;
        atomic_store_explicit(&observed, i, memory_order_release);
    }
    qsort(lat, (size_t)g_iters, sizeof(*lat), cmp_u64);
    const double us = 1e9 / (double)hz / 1000.0;
    printf("  %-14s p50 %7.2f us   p99 %7.2f us   p99.9 %7.2f us\n", MNAME[g_mode],
           lat[g_iters / 2] * us, lat[(int)(g_iters * 0.99)] * us, lat[(int)(g_iters * 0.999)] * us);
    fflush(stdout);
    free(lat);
    return NULL;
}

static void *writer_fn(void *arg) {
    (void)arg;
    pin(g_writer_cpu);
    for (int i = 1; i <= g_iters; i++) {
        while (atomic_load_explicit(&armed, memory_order_acquire) != i) { }
        /* let the waiter actually arm: busy-wait `delay_ns` on our own core so the
           measurement is store->observe and not barrier latency */
        { const uint64_t t_end = cntvct() + g_delay_ns;
          while (cntvct() < t_end) { } }
        store_ts = cntvct();
        __atomic_store_n(&flag, (uint32_t)i, __ATOMIC_RELEASE);
        while (atomic_load_explicit(&observed, memory_order_acquire) != i) { }
    }
    return NULL;
}

static void latency(int iters, int mode) {
    g_mode = mode;
    g_iters = iters;
    flag = 0;
    atomic_store(&armed, 0);
    atomic_store(&observed, 0);
    pthread_t w, r;
    pthread_create(&w, NULL, writer_fn, NULL);
    pthread_create(&r, NULL, waiter_fn, NULL);
    pthread_join(w, NULL);
    pthread_join(r, NULL);
}

// ---- idle cost: how does Linux account a thread that waits this way for 2 s? -------------
static double self_cpu(void) {
    char buf[1024];
    FILE *f = fopen("/proc/self/stat", "r");
    if (!f) return -1;
    if (!fgets(buf, sizeof(buf), f)) { fclose(f); return -1; }
    fclose(f);
    unsigned long long u = 0, s = 0;
    char *p = strrchr(buf, ')');
    if (!p) return -1;
    p += 2;                                     /* field 3 (state) */
    for (int i = 0; i < 11; i++) { p = strchr(p, ' '); if (!p) return -1; p++; }  /* field 14 */
    sscanf(p, "%llu %llu", &u, &s);
    return (double)(u + s) / 100.0;
}

static void *idle_fn(void *arg) {
    int mode = (int)(intptr_t)arg;
    const uint64_t hz = cntfrq();
    const struct timespec nap = {0, 50000};
    static volatile uint32_t dummy;
    dummy = 0;
    double c0 = self_cpu();
    uint64_t end = cntvct() + hz * 2;
    while (cntvct() < end) {
        if (mode == M_SPIN) {
            __atomic_load_n(&dummy, __ATOMIC_ACQUIRE);
        } else if (mode == M_WFE) {
            wait_change_u32(&dummy, dummy, cntvct() + hz / 1000);
        } else if (mode == M_WFE_UNARMED) {
            wfe_unarmed(cntvct() + hz / 1000);
        } else {
            nanosleep(&nap, NULL);
        }
    }
    double c1 = self_cpu();
    printf("  %-14s cpu over 2 s: %5.2f s  (%3.0f %% of a core)\n", MNAME[mode], c1 - c0,
           (c1 - c0) / 2.0 * 100.0);
    fflush(stdout);
    return NULL;
}

static void idle_cost(int cpu) {
    for (int m = 0; m < 4; m++) {
        pthread_t t;
        pthread_create(&t, NULL, idle_fn, (void *)(intptr_t)m);
        pthread_join(t, NULL);
        pin(cpu);
    }
}

int main(int argc, char **argv) {
    printf("AT_HWCAP2: WFXT=%d  CNTFRQ=%lu Hz  ncpu=%ld\n", wfe_available(),
           (unsigned long)cntfrq(), sysconf(_SC_NPROCESSORS_ONLN));
    if (!wfe_available()) return 3;

    if (argc >= 3 && strcmp(argv[1], "--idle") == 0) {
        pin(atoi(argv[2]));
        printf("idle cost, 2 s per method, pinned to cpu%d:\n", atoi(argv[2]));
        idle_cost(atoi(argv[2]));
        return 0;
    }
    if (argc < 4) {
        fprintf(stderr, "usage: %s <waiter_cpu> <writer_cpu> <iters>\n       %s --idle <cpu>\n",
                argv[0], argv[0]);
        return 1;
    }
    int wc = atoi(argv[1]), wrc = atoi(argv[2]), iters = atoi(argv[3]);
    if (argc >= 5) g_delay_ns = (uint64_t)atoll(argv[4]);
    g_writer_cpu = wrc;
    printf("store->observe latency, waiter cpu%d, writer cpu%d, n=%d, pre-store gap %lu us\n",
           wc, wrc, iters, (unsigned long)(g_delay_ns / 1000));
    for (int m = 0; m < 4; m++) {
        pin(wc);
        latency(iters, m);
    }
    return 0;
}
