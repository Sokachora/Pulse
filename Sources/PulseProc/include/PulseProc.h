#ifndef PULSE_PROC_H
#define PULSE_PROC_H

#include <stdint.h>

typedef struct {
    int32_t pid;
    uint32_t uid;
    uint64_t footprint;
    uint64_t start_time;
    uint64_t cpu_time_ns;
    char name[256];
} PulseProcessRecord;

// Fills up to `capacity` records and returns the number written.
int pulse_processes(PulseProcessRecord *buffer, int capacity);

// Re-reads the identity of one process. Returns 1 on success. Used right
// before killing to detect PID reuse.
int pulse_process_identity(int32_t pid, uint32_t *uid, uint64_t *start_time);

#endif
