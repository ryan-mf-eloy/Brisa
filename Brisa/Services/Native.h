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

/// One value of the system management controller, still in its own format.
typedef struct {
    char type[5];
    uint32_t size;
    uint8_t bytes[32];
} ControllerSample;

typedef struct {
    char name[64];
    double celsius;
} HeatSample;

HostSample br_host(void);
int br_pids(int32_t *buffer, int capacity);
int br_process(int32_t pid, ProcessSample *out, char *name, int capacity);

/// Full path of the program, or an empty text when macOS does not say.
int br_process_path(int32_t pid, char *out, int capacity);
/// Asks the program to end, or ends it. Only the same program that was read before: number and start time have to match.
/// Returns 0, or the error of the system.
int br_process_stop(int32_t pid, int64_t start, int force);

typedef struct {
    char name[16];
    char hardware[18];
    uint64_t received, sent;
    int32_t active;
} ConnectionSample;

typedef struct {
    char name[16];
    char text[46];
} AddressSample;

int br_connections(ConnectionSample *out, int capacity);
int br_addresses(AddressSample *out, int capacity);
/// Local address the Mac would use now to reach the internet, by IPv4 or IPv6. Nothing is sent.
int br_outgoing(int ipv6, char *out, int capacity);

// Temperature and fans. Everything here only reads: no function writes to the controller.
uint32_t br_controller_open(void);
void br_controller_close(uint32_t connection);
int br_controller_count(uint32_t connection);
int br_controller_key(uint32_t connection, int index, char *key);
int br_controller_read(uint32_t connection, const char *key, ControllerSample *out);
void *br_heat_open(void);
void br_heat_close(void *client);
int br_heat_read(void *client, HeatSample *out, int capacity);
/// Speed the processor may reach now, in percent, or -1 when macOS does not say.
int br_speed_limit(void);
