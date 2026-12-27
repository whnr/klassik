// Temporary simulator-only sampler. No allocation or symbol lookup while the main thread is suspended.
#include "FilterThreadProbe.h"
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/arm/thread_status.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

enum { max_samples = 4096, max_frames = 48 };

typedef struct {
    uint64_t wall;
    uint64_t heartbeat;
    int state;
    int running;
    int threads;
    uint64_t resident;
    int frames;
    uint64_t capture_end;
    int stable;
    uintptr_t pc[max_frames];
} Sample;

static Sample samples[max_samples];
static int count;
static pthread_t sampler;
static thread_t main_thread;
static atomic_bool stopped;
static _Atomic uint64_t heartbeat;

uint64_t filter_probe_now(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

void filter_probe_heartbeat(void) {
    atomic_store(&heartbeat, filter_probe_now());
}

static int state_of(thread_t thread) {
    thread_basic_info_data_t info;
    mach_msg_type_number_t size = THREAD_BASIC_INFO_COUNT;
    if (thread_info(thread, THREAD_BASIC_INFO, (thread_info_t)&info, &size) != KERN_SUCCESS)
        return -1;
    return info.run_state;
}

static void stack_of(Sample *sample) {
    if (thread_suspend(main_thread) != KERN_SUCCESS)
        return;
    arm_thread_state64_t state;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(main_thread, ARM_THREAD_STATE64, (thread_state_t)&state, &size) == KERN_SUCCESS) {
        sample->pc[sample->frames++] = arm_thread_state64_get_pc(state);
        uintptr_t frame = arm_thread_state64_get_fp(state);
        while (frame && sample->frames < max_frames) {
            uintptr_t pair[2];
            vm_size_t read = 0;
            if (vm_read_overwrite(mach_task_self(), frame, sizeof(pair), (vm_address_t)pair, &read)
                    != KERN_SUCCESS || read != sizeof(pair))
                break;
            sample->pc[sample->frames++] = pair[1];
            if (pair[0] <= frame || pair[0] - frame > 1024 * 1024 || pair[0] % 16)
                break;
            frame = pair[0];
        }
    }
    thread_resume(main_thread);
}

static void collect(Sample *sample, thread_t self) {
    sample->running = -1;
    sample->threads = -1;
    thread_act_array_t threads;
    mach_msg_type_number_t size;
    if (task_threads(mach_task_self(), &threads, &size) == KERN_SUCCESS) {
        sample->running = 0;
        sample->threads = 0;
        for (mach_msg_type_number_t i = 0; i < size; ++i) {
            if (threads[i] != self) {
                ++sample->threads;
                if (state_of(threads[i]) == TH_STATE_RUNNING)
                    ++sample->running;
            }
            mach_port_deallocate(mach_task_self(), threads[i]);
        }
        vm_deallocate(mach_task_self(), (vm_address_t)threads, size * sizeof(thread_t));
    }
    mach_task_basic_info_data_t memory;
    mach_msg_type_number_t memory_size = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&memory, &memory_size) == KERN_SUCCESS)
        sample->resident = memory.resident_size;
    sample->state = state_of(main_thread);
    sample->wall = filter_probe_now();
    stack_of(sample);
    sample->capture_end = filter_probe_now();
    sample->stable = atomic_load(&heartbeat) == sample->heartbeat;
}

static void *run(void *unused) {
    (void)unused;
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    thread_t self = mach_thread_self();
    while (!atomic_load(&stopped)) {
        uint64_t last = atomic_load(&heartbeat);
        uint64_t now = filter_probe_now();
        // Begin before 100 ms so a gap just over the limit still has a sample.
        if (now >= last && now - last >= 50 * 1000 * 1000 && count < max_samples) {
            Sample *sample = &samples[count++];
            *sample = (Sample){.wall = now, .heartbeat = last};
            collect(sample, self);
        }
        usleep(10000);
    }
    mach_port_deallocate(mach_task_self(), self);
    return NULL;
}

int filter_probe_start(void) {
    count = 0;
    main_thread = mach_thread_self();
    atomic_store(&stopped, false);
    filter_probe_heartbeat();
    int result = pthread_create(&sampler, NULL, run, NULL);
    if (result)
        mach_port_deallocate(mach_task_self(), main_thread);
    return result;
}

int filter_probe_stop(const char *path, int trial, const char *kind) {
    atomic_store(&stopped, true);
    pthread_join(sampler, NULL);
    mach_port_deallocate(mach_task_self(), main_thread);
    FILE *file = fopen(path, "a");
    if (!file)
        return -1;
    fprintf(file, "trial=%d kind=%s samples=%d capacity=%d\n", trial, kind, count, max_samples);
    for (int i = 0; i < count; ++i) {
        Sample *sample = &samples[i];
        fprintf(file, "trial=%d kind=%s sample=%llu heartbeat=%llu state=%d running=%d threads=%d resident=%llu frames=%d stable=%d capture-end=%llu\n",
                trial, kind, (unsigned long long)sample->wall, (unsigned long long)sample->heartbeat,
                sample->state, sample->running, sample->threads, (unsigned long long)sample->resident, sample->frames,
                sample->stable, (unsigned long long)sample->capture_end);
        for (int j = 0; j < sample->frames; ++j) {
            Dl_info info;
            uintptr_t pc = sample->pc[j];
            if (dladdr((void *)pc, &info)) {
                fprintf(file, "  %s + 0x%lx %s\n", info.dli_fname,
                        (unsigned long)(pc - (uintptr_t)info.dli_fbase), info.dli_sname ?: "?");
            } else {
                fprintf(file, "  0x%lx\n", (unsigned long)pc);
            }
        }
    }
    return fclose(file);
}
