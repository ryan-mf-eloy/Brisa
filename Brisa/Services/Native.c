#include "Native.h"
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <libproc.h>
#include <dlfcn.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
#include <IOKit/pwr_mgt/IOPMLib.h>

HostSample br_host(void) {
    HostSample sample = {0};
    mach_port_t host = mach_host_self();
    host_cpu_load_info_data_t cpu;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &count) == KERN_SUCCESS) {
        sample.user = cpu.cpu_ticks[CPU_STATE_USER];
        sample.system = cpu.cpu_ticks[CPU_STATE_SYSTEM];
        sample.nice = cpu.cpu_ticks[CPU_STATE_NICE];
        sample.idle = cpu.cpu_ticks[CPU_STATE_IDLE];
        sample.cpuOK = 1;
    }
    vm_statistics64_data_t vm;
    vm_size_t page;
    count = HOST_VM_INFO64_COUNT;
    if (host_page_size(host, &page) == KERN_SUCCESS &&
        host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count) == KERN_SUCCESS) {
        sample.anonymous = vm.internal_page_count;
        sample.purgeable = vm.purgeable_count;
        sample.wired = vm.wire_count;
        sample.compressed = vm.compressor_page_count;
        sample.page = page;
        sample.memoryOK = 1;
    }
    mach_port_deallocate(mach_task_self(), host);
    // Optional kernel indicator. It may be missing or restricted on some releases.
    size_t size = sizeof(sample.pressure);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &sample.pressure, &size, NULL, 0)) sample.pressure = 0;
    return sample;
}

int br_pids(int32_t *buffer, int capacity) {
    return proc_listallpids(buffer, capacity * (int)sizeof(int32_t));
}

int br_process(int32_t pid, ProcessSample *out, char *name, int capacity) {
    struct proc_taskallinfo info;
    if (proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, sizeof(info)) != sizeof(info)) return 0;
    out->uid = info.pbsd.pbi_uid;
    out->start = (int64_t)info.pbsd.pbi_start_tvsec * 1000000LL + info.pbsd.pbi_start_tvusec;
    out->resident = info.ptinfo.pti_resident_size;
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    out->seconds = ((double)info.ptinfo.pti_total_user + info.ptinfo.pti_total_system) * tb.numer / tb.denom / 1e9;
    if (capacity > 0 && name) {
        strlcpy(name, info.pbsd.pbi_name[0] ? info.pbsd.pbi_name : info.pbsd.pbi_comm, capacity);
    }
    return 1;
}

int br_process_path(int32_t pid, char *out, int capacity) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    int length = proc_pidpath(pid, path, sizeof(path));
    if (length <= 0 || length >= capacity) return 0;
    strlcpy(out, path, capacity);
    return 1;
}

int br_process_stop(int32_t pid, int64_t start, int force) {
    ProcessSample now;
    if (pid <= 1 || pid == getpid()) return EPERM;
    if (!br_process(pid, &now, NULL, 0) || now.start != start) return ESRCH;
    if (now.uid != getuid()) return EPERM;
    return kill(pid, force ? SIGKILL : SIGTERM) == 0 ? 0 : errno;
}

int br_connections(ConnectionSample *out, int capacity) {
    int request[] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0};
    size_t size = 0;
    if (sysctl(request, 6, NULL, &size, NULL, 0) != 0 || size == 0) return 0;
    size += size / 4;
    char *buffer = malloc(size);
    if (!buffer) return 0;
    if (sysctl(request, 6, buffer, &size, NULL, 0) != 0) {
        free(buffer);
        return 0;
    }
    int found = 0;
    for (char *at = buffer; at + sizeof(struct if_msghdr) <= buffer + size && found < capacity;) {
        struct if_msghdr *header = (struct if_msghdr *)at;
        if (header->ifm_msglen == 0) break;
        if (header->ifm_type == RTM_IFINFO2) {
            struct if_msghdr2 *info = (struct if_msghdr2 *)at;
            ConnectionSample *sample = &out[found];
            memset(sample, 0, sizeof(*sample));
            char name[IF_NAMESIZE];
            if (if_indextoname(info->ifm_index, name)) {
                strlcpy(sample->name, name, sizeof(sample->name));
                sample->received = info->ifm_data.ifi_ibytes;
                sample->sent = info->ifm_data.ifi_obytes;
                sample->active = (info->ifm_flags & IFF_UP) && (info->ifm_flags & IFF_RUNNING);
                struct sockaddr_dl *link = (struct sockaddr_dl *)(info + 1);
                if (link->sdl_family == AF_LINK && link->sdl_alen == 6) {
                    const unsigned char *b = (const unsigned char *)LLADDR(link);
                    snprintf(sample->hardware, sizeof(sample->hardware), "%02x:%02x:%02x:%02x:%02x:%02x",
                             b[0], b[1], b[2], b[3], b[4], b[5]);
                }
                found++;
            }
        }
        at += header->ifm_msglen;
    }
    free(buffer);
    return found;
}

static int written(const struct sockaddr *address, char *out, int capacity) {
    const void *value = address->sa_family == AF_INET ? (const void *)&((const struct sockaddr_in *)address)->sin_addr
                                                      : (const void *)&((const struct sockaddr_in6 *)address)->sin6_addr;
    return inet_ntop(address->sa_family, value, out, capacity) != NULL;
}

int br_addresses(AddressSample *out, int capacity) {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return 0;
    int found = 0;
    for (struct ifaddrs *item = list; item && found < capacity; item = item->ifa_next) {
        if (!item->ifa_addr) continue;
        int family = item->ifa_addr->sa_family;
        if (family != AF_INET && family != AF_INET6) continue;
        strlcpy(out[found].name, item->ifa_name, sizeof(out[found].name));
        if (written(item->ifa_addr, out[found].text, sizeof(out[found].text))) found++;
    }
    freeifaddrs(list);
    return found;
}

int br_outgoing(int ipv6, char *out, int capacity) {
    // Connecting a datagram socket only chooses the route. The destinations are reserved for documentation.
    struct sockaddr_storage target = {0}, local = {0};
    socklen_t size = ipv6 ? sizeof(struct sockaddr_in6) : sizeof(struct sockaddr_in);
    if (ipv6) {
        struct sockaddr_in6 *to = (struct sockaddr_in6 *)&target;
        to->sin6_family = AF_INET6;
        to->sin6_len = sizeof(*to);
        to->sin6_port = htons(9);
        inet_pton(AF_INET6, "2001:db8::1", &to->sin6_addr);
    } else {
        struct sockaddr_in *to = (struct sockaddr_in *)&target;
        to->sin_family = AF_INET;
        to->sin_len = sizeof(*to);
        to->sin_port = htons(9);
        inet_pton(AF_INET, "192.0.2.1", &to->sin_addr);
    }
    int handle = socket(ipv6 ? AF_INET6 : AF_INET, SOCK_DGRAM, 0);
    if (handle < 0) return 0;
    socklen_t length = sizeof(local);
    int fine = connect(handle, (struct sockaddr *)&target, size) == 0 &&
               getsockname(handle, (struct sockaddr *)&local, &length) == 0 &&
               written((struct sockaddr *)&local, out, capacity);
    close(handle);
    return fine;
}

// The controller answers one structure per call. The layout comes from Apple's own open source (IOKitUser).
enum { ControllerCall = 2, ReadValue = 5, ReadKeyAt = 8, ReadInfo = 9 };

typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} ControllerMessage;
_Static_assert(sizeof(ControllerMessage) == 80, "The controller expects 80 bytes");

static uint32_t code(const char *text) {
    return (uint32_t)(uint8_t)text[0] << 24 | (uint32_t)(uint8_t)text[1] << 16 | (uint32_t)(uint8_t)text[2] << 8 |
           (uint8_t)text[3];
}

static void letters(uint32_t code, char *out) {
    for (int i = 0; i < 4; i++) out[i] = (char)(code >> (24 - 8 * i) & 255);
    out[4] = 0;
}

static int ask(io_connect_t connection, ControllerMessage *message) {
    ControllerMessage answer = {0};
    size_t size = sizeof(answer);
    kern_return_t status =
        IOConnectCallStructMethod(connection, ControllerCall, message, sizeof(*message), &answer, &size);
    if (status != KERN_SUCCESS || size != sizeof(answer) || answer.result != 0) return 0;
    *message = answer;
    return 1;
}

int br_controller_read(uint32_t connection, const char *key, ControllerSample *out) {
    if (!connection || strlen(key) != 4) return 0;
    ControllerMessage message = {.key = code(key), .command = ReadInfo};
    if (!ask(connection, &message)) return 0;
    uint32_t size = message.info.size, type = message.info.type;
    if (size == 0 || size > sizeof(message.bytes)) return 0;
    message = (ControllerMessage){.key = code(key), .command = ReadValue};
    message.info.size = size;
    if (!ask(connection, &message)) return 0;
    letters(type, out->type);
    out->size = size;
    memcpy(out->bytes, message.bytes, sizeof(out->bytes));
    return 1;
}

int br_controller_count(uint32_t connection) {
    ControllerSample sample;
    if (!br_controller_read(connection, "#KEY", &sample) || sample.size != 4) return 0;
    uint32_t count = code((const char *)sample.bytes);
    return count < 20000 ? (int)count : 0;
}

int br_controller_key(uint32_t connection, int index, char *key) {
    ControllerMessage message = {.index = (uint32_t)index, .command = ReadKeyAt};
    if (!ask(connection, &message)) return 0;
    letters(message.key, key);
    return 1;
}

uint32_t br_controller_open(void) {
    io_iterator_t services = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSMC"), &services) != KERN_SUCCESS)
        return 0;
    io_connect_t found = 0;
    io_service_t service;
    while ((service = IOIteratorNext(services))) {
        io_connect_t connection = 0;
        // More than one service can have this class. The right one answers how many keys it has.
        if (!found && IOServiceOpen(service, mach_task_self(), 0, &connection) == KERN_SUCCESS) {
            if (br_controller_count(connection) > 0) found = connection;
            else IOServiceClose(connection);
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(services);
    return found;
}

void br_controller_close(uint32_t connection) {
    if (connection) IOServiceClose(connection);
}

// Apple Silicon also publishes temperatures as input events. These four functions are not in the public headers, so
// they are looked up while running: if a system does not have them, Brisa goes on without this source.
typedef IOHIDEventSystemClientRef (*EventClientCreate)(CFAllocatorRef);
typedef int (*EventClientMatch)(IOHIDEventSystemClientRef, CFDictionaryRef);
typedef CFTypeRef (*EventCopy)(IOHIDServiceClientRef, int64_t, int32_t, int64_t);
typedef double (*EventValue)(CFTypeRef, int32_t);
enum { VendorPage = 0xff00, TemperatureUsage = 5, TemperatureEvent = 15 };

void *br_heat_open(void) {
    EventClientCreate create = (EventClientCreate)dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCreate");
    EventClientMatch match = (EventClientMatch)dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientSetMatching");
    if (!create || !match) return NULL;
    IOHIDEventSystemClientRef client = create(kCFAllocatorDefault);
    if (!client) return NULL;
    int page = VendorPage, usage = TemperatureUsage;
    CFNumberRef numbers[2] = {
        CFNumberCreate(NULL, kCFNumberIntType, &page), CFNumberCreate(NULL, kCFNumberIntType, &usage)};
    CFStringRef names[2] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
    CFDictionaryRef filter = CFDictionaryCreate(
        NULL, (const void **)names, (const void **)numbers, 2, &kCFTypeDictionaryKeyCallBacks,
        &kCFTypeDictionaryValueCallBacks);
    match(client, filter);
    CFRelease(filter);
    CFRelease(numbers[0]);
    CFRelease(numbers[1]);
    return (void *)client;
}

void br_heat_close(void *client) {
    if (client) CFRelease(client);
}

int br_heat_read(void *client, HeatSample *out, int capacity) {
    EventCopy copy = (EventCopy)dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyEvent");
    EventValue value = (EventValue)dlsym(RTLD_DEFAULT, "IOHIDEventGetFloatValue");
    if (!client || !copy || !value) return 0;
    CFArrayRef services = IOHIDEventSystemClientCopyServices((IOHIDEventSystemClientRef)client);
    if (!services) return 0;
    int found = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(services) && found < capacity; i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        CFTypeRef name = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
        if (!name) continue;
        CFTypeRef event = NULL;
        if (CFGetTypeID(name) == CFStringGetTypeID() &&
            CFStringGetCString(name, out[found].name, sizeof(out[found].name), kCFStringEncodingUTF8))
            event = copy(service, TemperatureEvent, 0, 0);
        if (event) {
            out[found++].celsius = value(event, TemperatureEvent << 16);
            CFRelease(event);
        }
        CFRelease(name);
    }
    CFRelease(services);
    return found;
}

int br_speed_limit(void) {
    CFDictionaryRef status = NULL;
    if (IOPMCopyCPUPowerStatus(&status) != kIOReturnSuccess || !status) return -1;
    int percent = -1;
    CFTypeRef number = CFDictionaryGetValue(status, CFSTR(kIOPMCPUPowerLimitProcessorSpeedKey));
    if (number && CFGetTypeID(number) == CFNumberGetTypeID()) CFNumberGetValue(number, kCFNumberIntType, &percent);
    CFRelease(status);
    return percent >= 0 && percent <= 100 ? percent : -1;
}
