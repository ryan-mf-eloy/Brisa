#include "Native.h"
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <libproc.h>
#include <string.h>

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
