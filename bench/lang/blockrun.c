/* Run a program N times back to back and check every answer.

     blockrun N EXPECT [ENV=VALUE ...] -- PROGRAM ARGS...

   Each run's stdout is captured and its last number compared with EXPECT
   (EXPECT "-" accepts any number); its stderr is discarded. The first wrong
   answer or failure stops the block with exit status 3. At the end one line
   goes to stdout:

     n=N ok=N t_start=T0 t_end=T1 max_rss_kb=R result=X

   t_start and t_end are CLOCK_MONOTONIC seconds around the N runs, so the
   energy of the block can be cut to exactly that window; max_rss_kb is the
   largest resident set of any run (getrusage RUSAGE_CHILDREN). The runs are
   back to back: the only work between two of them is a fork, an exec and a
   wait. Used by bench/lang/run.py for both experiments (N = 1 in B). */
#define _GNU_SOURCE
#define _DARWIN_C_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>

static double now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

static char buf[1 << 16];

int main(int argc, char **argv) {
  if (argc < 5) { fprintf(stderr, "usage: blockrun N EXPECT [ENV=V ...] -- PROGRAM ARGS...\n"); return 2; }
  long n = atol(argv[1]);
  const char *expect = argv[2];
  int i = 3;
  for (; i < argc && strcmp(argv[i], "--"); i++) putenv(argv[i]);
  if (i >= argc - 1) { fprintf(stderr, "blockrun: no program after --\n"); return 2; }
  char **cmd = argv + i + 1;
  char last[64] = "";
  long ok = 0;
  int devnull = open("/dev/null", O_WRONLY);
  double t0 = now();
  for (long r = 0; r < n; r++) {
    int p[2];
    if (pipe(p)) { perror("pipe"); return 2; }
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 2; }
    if (pid == 0) {
      dup2(p[1], 1); dup2(devnull, 2); close(p[0]); close(p[1]);
      execvp(cmd[0], cmd);
      _exit(127);
    }
    close(p[1]);
    size_t len = 0; ssize_t k;
    while ((k = read(p[0], buf + len, sizeof buf - 1 - len)) > 0) {
      len += (size_t)k;
      if (len >= sizeof buf - 1) len = 0;   /* keep reading; only the end matters */
    }
    close(p[0]);
    buf[len] = 0;
    int st;
    if (waitpid(pid, &st, 0) < 0) { perror("waitpid"); return 2; }
    /* the last run of digits in the output */
    char *e = buf + len;
    while (e > buf && (e[-1] < '0' || e[-1] > '9')) e--;
    char *s = e;
    while (s > buf && s[-1] >= '0' && s[-1] <= '9') s--;
    size_t dl = (size_t)(e - s) < sizeof last - 1 ? (size_t)(e - s) : sizeof last - 1;
    memcpy(last, s, dl); last[dl] = 0;
    if (!WIFEXITED(st) || WEXITSTATUS(st) != 0 || dl == 0 ||
        (strcmp(expect, "-") && strcmp(expect, last))) {
      double t1 = now();
      printf("n=%ld ok=%ld t_start=%.6f t_end=%.6f failed_run=%ld exit=%d result=%s expected=%s\n",
             n, ok, t0, t1, r + 1, WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st), last, expect);
      return 3;
    }
    ok++;
  }
  double t1 = now();
  struct rusage ru;
  getrusage(RUSAGE_CHILDREN, &ru);
#ifdef __APPLE__
  long rss = (long)(ru.ru_maxrss / 1024);
#else
  long rss = (long)ru.ru_maxrss;
#endif
  printf("n=%ld ok=%ld t_start=%.6f t_end=%.6f max_rss_kb=%ld result=%s\n", n, ok, t0, t1, rss, last);
  return 0;
}
