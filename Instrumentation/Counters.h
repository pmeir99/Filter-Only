#include <stdint.h>
typedef struct {
    uint64_t userNs, systemNs, footprint, resident, peak, wired, reads, writes, logicalWrites, pageins, wakes, instructions, cycles;
    uint64_t gpuRaw;
    int threads, faults, switches, gpuAvailable;
} FilterCounters;
int filterCounters(int pid, FilterCounters *out);
int animeWindows(const uint8_t *gray,int width,int height,int *xy,int capacity);
typedef struct { int pid, category; uint64_t cpuNs; } PanelProcessCPU;
int filterPanelProcesses(PanelProcessCPU *rows, int capacity);
