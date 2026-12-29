#pragma once
#include <stdint.h>

typedef struct {
    uint64_t user, system, nice, idle;
    int64_t anonymous, purgeable, wired, compressed, page;
    int32_t cpuOK, memoryOK, pressure;
} HostSample;

typedef struct {
    int64_t start, resident;
    uint32_t uid;
    double seconds;
} ProcessSample;

HostSample br_host(void);
int br_pids(int32_t *buffer, int capacity);
int br_process(int32_t pid, ProcessSample *out, char *name, int capacity);
