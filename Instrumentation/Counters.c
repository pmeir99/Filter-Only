#include "Counters.h"
#include <libproc.h>
#include <sys/resource.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <unistd.h>
int filterCounters(int pid, FilterCounters *o) {
    struct rusage_info_v4 r = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&r)) return 0;
    mach_timebase_info_data_t t;
    mach_timebase_info(&t);
    o->userNs = (__uint128_t)r.ri_user_time * t.numer / t.denom;
    o->systemNs = (__uint128_t)r.ri_system_time * t.numer / t.denom;
    o->resident=r.ri_resident_size; o->wired=r.ri_wired_size; o->footprint=r.ri_phys_footprint;
    o->peak=r.ri_lifetime_max_phys_footprint; o->reads=r.ri_diskio_bytesread; o->writes=r.ri_diskio_byteswritten;
    o->logicalWrites=r.ri_logical_writes; o->pageins=r.ri_pageins; o->wakes=r.ri_interrupt_wkups;
    o->instructions=r.ri_instructions; o->cycles=r.ri_cycles;
    struct proc_taskinfo p = {0};
    if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &p, sizeof(p)) == sizeof(p)) {
        o->threads=p.pti_threadnum; o->faults=p.pti_faults; o->switches=p.pti_csw;
    }
    if (pid == getpid()) {
        task_power_info_v2_data_t power = {0};
        mach_msg_type_number_t count = TASK_POWER_INFO_V2_COUNT;
        if (task_info(mach_task_self(), TASK_POWER_INFO_V2, (task_info_t)&power, &count) == KERN_SUCCESS) {
            o->gpuAvailable=1; o->gpuRaw=power.gpu_energy.task_gpu_utilisation;
        }
    }
    return 1;
}
