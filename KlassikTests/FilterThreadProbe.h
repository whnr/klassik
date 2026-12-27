#include <stdint.h>

uint64_t filter_probe_now(void);
int filter_probe_start(void);
void filter_probe_heartbeat(void);
int filter_probe_stop(const char *path, int trial, const char *kind);
