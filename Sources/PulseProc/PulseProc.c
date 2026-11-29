#include "PulseProc.h"

#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint64_t absolute_to_ns(uint64_t value) {
    static mach_timebase_info_data_t timebase;
    if (timebase.denom == 0) {
        mach_timebase_info(&timebase);
    }
    if (timebase.denom == 0) {
        return value;
    }
    return value * (uint64_t)timebase.numer / (uint64_t)timebase.denom;
}

static int read_bsd_info(pid_t pid, struct proc_bsdinfo *info) {
    memset(info, 0, sizeof(*info));
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, info, (int)sizeof(*info))
        == (int)sizeof(*info);
}

int pulse_processes(PulseProcessRecord *buffer, int capacity) {
    if (buffer == NULL || capacity <= 0) {
        return 0;
    }

    int estimate = proc_listallpids(NULL, 0);
    if (estimate <= 0) {
        return 0;
    }

    int allocated = estimate + 32;
    pid_t *pids = calloc((size_t)allocated, sizeof(pid_t));
    if (pids == NULL) {
        return 0;
    }

    int actual = proc_listallpids(pids, allocated * (int)sizeof(pid_t));
    if (actual <= 0) {
        free(pids);
        return 0;
    }

    int output = 0;
    for (int index = 0; index < actual && output < capacity; index++) {
        pid_t pid = pids[index];
        if (pid <= 0) {
            continue;
        }

        struct rusage_info_v6 usage;
        memset(&usage, 0, sizeof(usage));
        if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&usage) != 0) {
            continue;
        }

        // Skip tiny helper processes before the two extra identity syscalls.
        if (usage.ri_phys_footprint < (uint64_t)1 * 1024 * 1024) {
            continue;
        }

        char name[256];
        memset(name, 0, sizeof(name));
        if (proc_name(pid, name, (uint32_t)sizeof(name)) <= 0) {
            snprintf(name, sizeof(name), "PID %d", pid);
        }

        uint32_t uid = (uint32_t)-1;
        uint64_t start_time = 0;
        struct proc_bsdinfo bsd;
        if (read_bsd_info(pid, &bsd)) {
            uid = bsd.pbi_uid;
            start_time = (uint64_t)bsd.pbi_start_tvsec * 1000000ull
                + (uint64_t)bsd.pbi_start_tvusec;
        }

        uint64_t cpu_absolute = usage.ri_user_time + usage.ri_system_time;

        buffer[output].pid = pid;
        buffer[output].uid = uid;
        buffer[output].footprint = usage.ri_phys_footprint;
        buffer[output].start_time = start_time;
        buffer[output].cpu_time_ns = absolute_to_ns(cpu_absolute);
        strncpy(buffer[output].name, name, sizeof(buffer[output].name) - 1);
        buffer[output].name[sizeof(buffer[output].name) - 1] = '\0';
        output++;
    }

    free(pids);
    return output;
}

int pulse_process_identity(int32_t pid, uint32_t *uid, uint64_t *start_time) {
    if (pid <= 0) {
        return 0;
    }

    struct proc_bsdinfo bsd;
    if (!read_bsd_info(pid, &bsd)) {
        return 0;
    }

    if (uid != NULL) {
        *uid = bsd.pbi_uid;
    }
    if (start_time != NULL) {
        *start_time = (uint64_t)bsd.pbi_start_tvsec * 1000000ull
            + (uint64_t)bsd.pbi_start_tvusec;
    }
    return 1;
}
