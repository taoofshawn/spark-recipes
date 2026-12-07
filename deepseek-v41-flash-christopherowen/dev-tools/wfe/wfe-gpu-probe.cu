// wfe-gpu-probe.cu — does a GPU store wake a core parked in WFET on THIS unit?
//
// This is THE question. A CPU-woken monitor is worth nothing to sparknet's proxy: the
// doorbell (ctrl[0]) is rung by a GPU kernel writing a mapped host page. If the GPU store
// does not wake the armed monitor, LDXR+WFET degrades to the unarmed control (~90 us per
// slice) and must not be adopted.
//
// Controls, per the gist's §4.1:
//   spin          — baseline ldr load-acquire loop
//   ldxr+wfet     — armed monitor, GPU writer
//   ldr+wfet      — no exclusive monitor: if this matches "armed", the effect is the event
//                   stream, not the GPU store, and the patch is worthless
//
// The reported latency includes the GPU-side delay on purpose: spin sets the reference, and a
// waiter that is NOT woken by the GPU store shows up as gpu_delay plus up to one 1 ms WFET
// slice (or one ~131 us event-stream tick), which is unambiguous against spin.
//
// Usage: ./wfe-gpu-probe <iters> <gpu_delay_iters> [cpu]
// Build: nvcc -O2 -arch=sm_121 -o wfe-gpu-probe wfe-gpu-probe.cu

#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <ctime>
#include <sched.h>
#include <sys/auxv.h>
#include <unistd.h>
#include <cuda/atomic>
#include <cuda_runtime.h>

#ifndef HWCAP2_WFXT
#define HWCAP2_WFXT (1UL << 31)
#endif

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

// Arm the exclusive monitor on *p and park until it changes, an event arrives, or deadline.
static inline void wait_change_u32(volatile uint32_t *p, uint32_t old, uint64_t deadline) {
    uint32_t tmp;
    __asm__ volatile("mov x9, %[dl]\n\t"
                     "sevl\n\t"
                     "wfe\n\t"
                     "ldxr %w[tmp], %[v]\n\t"
                     "eor %w[tmp], %w[tmp], %w[old]\n\t"
                     "cbnz %w[tmp], 1f\n\t"
                     ".inst 0xd5031009\n\t" /* wfet x9 */
                     "1:"
                     : [tmp] "=&r"(tmp), [v] "+Q"(*p)
                     : [old] "r"(old), [dl] "r"(deadline)
                     : "x9", "memory");
    (void)tmp;
}

// Same park, monitor NOT armed on *p: only events/time wake it.
static inline void wfe_no_monitor(uint64_t deadline) {
    __asm__ volatile("sevl\n\t"
                     "wfe\n\t"
                     "mov x9, %[dl]\n\t"
                     ".inst 0xd5031009\n\t"
                     : : [dl] "r"(deadline) : "x9", "memory");
}

__global__ void set_flag(uint32_t *flag, uint32_t seq) {
    cuda::atomic_ref<uint32_t, cuda::thread_scope_system>(*flag).store(seq, cuda::memory_order_release);
}

// GPU-side delay so the store lands while the host is genuinely parked.
__global__ void delay_kernel(float *out, unsigned n) {
    float x = threadIdx.x == 0 ? 1.0f : 2.0f;
    for (unsigned i = 0; i < n; i++) x = fmaf(x, 1.0000001f, 0.0000001f);
    out[0] = x;
}

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static const char *MNAME[] = {"spin (ldr)", "ldxr + wfet", "ldr + wfet (no monitor)"};

int main(int argc, char **argv) {
    const int iters = argc > 1 ? atoi(argv[1]) : 1000;
    const unsigned gpu_delay = argc > 2 ? (unsigned)atol(argv[2]) : 200000u;

    printf("HWCAP2_WFXT=%d  CNTFRQ=%lu Hz  n=%d  gpu_delay=%u iters\n",
           (int)((getauxval(AT_HWCAP2) & HWCAP2_WFXT) != 0), (unsigned long)cntfrq(), iters, gpu_delay);
    if (!(getauxval(AT_HWCAP2) & HWCAP2_WFXT)) return 3;

    if (argc > 3) {
        cpu_set_t cs;
        CPU_ZERO(&cs);
        CPU_SET(atoi(argv[3]), &cs);
        if (sched_setaffinity(0, sizeof(cs), &cs) != 0) { perror("sched_setaffinity"); return 2; }
        printf("host waiter pinned to cpu%d\n", atoi(argv[3]));
    }
    cudaDeviceProp prop;
    cudaGetDeviceProperties(&prop, 0);
    printf("device: %s (sm_%d%d)\n", prop.name, prop.major, prop.minor);

    void *raw = nullptr;
    if (posix_memalign(&raw, 4096, 4096) != 0) return 2;
    memset(raw, 0, 4096);
    uint32_t *host = (uint32_t *)raw;
    uint32_t *dev_flag = nullptr;
    float *dev_out = nullptr;
    if (cudaHostRegister(raw, 4096, cudaHostRegisterMapped) != cudaSuccess) {
        fprintf(stderr, "cudaHostRegister: %s\n", cudaGetErrorString(cudaGetLastError()));
        return 2;
    }
    cudaHostGetDevicePointer((void **)&dev_flag, host, 0);
    cudaMalloc(&dev_out, 4096);
    cudaStream_t s;
    cudaStreamCreateWithFlags(&s, cudaStreamNonBlocking);

    // Warm-up: context, JIT and the first launch cost must not leak into the measurement.
    set_flag<<<1, 1, 0, s>>>(dev_flag, 999u);
    cudaStreamSynchronize(s);

    const uint64_t hz = cntfrq();
    const uint64_t slice = hz / 1000;
    uint64_t *lat = (uint64_t *)calloc((size_t)iters, sizeof(*lat));
    const double us = 1e9 / (double)hz / 1000.0;

    for (int m = 0; m < 3; m++) {
        for (int i = 1; i <= iters; i++) {
            // Stream order: the GPU burns gpu_delay, then stores i. The host parks first.
            delay_kernel<<<1, 1, 0, s>>>(dev_out, gpu_delay);
            set_flag<<<1, 1, 0, s>>>(dev_flag, (uint32_t)i);
            const uint64_t t0 = cntvct();
            if (m == 0) {
                while (__atomic_load_n(host, __ATOMIC_ACQUIRE) != (uint32_t)i) { }
            } else if (m == 1) {
                uint32_t v;
                while ((v = __atomic_load_n(host, __ATOMIC_ACQUIRE)) != (uint32_t)i)
                    wait_change_u32(host, v, cntvct() + slice);
            } else {
                while (__atomic_load_n(host, __ATOMIC_ACQUIRE) != (uint32_t)i)
                    wfe_no_monitor(cntvct() + slice);
            }
            lat[i - 1] = cntvct() - t0;
            cudaStreamSynchronize(s);   // drain; the launch cost is outside the timed window
        }
        qsort(lat, (size_t)iters, sizeof(*lat), cmp_u64);
        printf("  %-26s p50 %8.2f us   p99 %8.2f us   p99.9 %8.2f us\n",
               MNAME[m], lat[iters / 2] * us, lat[(int)(iters * 0.99)] * us,
               lat[(int)(iters * 0.999)] * us);
        fflush(stdout);
    }
    return 0;
}
