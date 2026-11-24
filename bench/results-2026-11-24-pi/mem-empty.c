#include <stdio.h>
#include <sys/resource.h>
int main(void) { struct rusage ru; getrusage(RUSAGE_SELF, &ru);
#ifdef __APPLE__
  ru.ru_maxrss /= 1024;
#endif
  fprintf(stderr, "memstats peak_rss_kb=%ld\n", (long)ru.ru_maxrss); puts("0"); return 0; }
