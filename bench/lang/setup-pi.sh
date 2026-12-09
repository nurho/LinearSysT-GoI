#!/bin/sh
# Install what bench/lang needs on a Raspberry Pi 5 (Raspberry Pi OS / Debian,
# 64-bit), check the disk first and print every tool's version at the end.
#
#     sh bench/lang/setup-pi.sh            # needs sudo for apt
#
# Packages: build-essential (cc), ghc and libghc-vector-dev, default-jdk,
# rustc and cargo, pypy3, python3 and python3-matplotlib (for summarise.py),
# linux-perf, time (GNU /usr/bin/time -v), cpufrequtils (or linux-cpupower
# where cpufrequtils is gone). Download about 300 MB, about 2 GB installed;
# 10-20 minutes on a Pi 5 with a reasonable connection.
#
# Note: cpufrequtils may set a governor at boot (/etc/default/cpufrequtils).
# run.py records the governor seen by its first run after each boot as the
# "boot default", so the default-gov script measures whatever this Pi really
# boots with. Nothing here changes the governor now.
set -u

need_mb=4000
free_mb=$(df -Pm / | awk 'NR==2 {print $4}')
echo "free space on /: ${free_mb} MB (need about ${need_mb} MB with room for builds and results)"
if [ "${free_mb}" -lt "${need_mb}" ]; then
  echo "NOT ENOUGH DISK: free some space first" >&2
  exit 1
fi

sudo apt-get update || exit 1
for p in build-essential ghc libghc-vector-dev default-jdk rustc cargo pypy3 python3 \
         python3-matplotlib linux-perf time; do
  sudo apt-get install -y "$p" || echo "WARNING: could not install $p"
done
sudo apt-get install -y cpufrequtils || sudo apt-get install -y linux-cpupower || \
  echo "WARNING: neither cpufrequtils nor linux-cpupower (run.py writes sysfs itself, so this is optional)"

echo
echo "=== versions"
cc --version | head -1
ghc --version
ghc-pkg list --simple-output vector 2>/dev/null | grep -q vector && echo "haskell vector: yes" || echo "haskell vector: NO (store-vector will be skipped)"
java -version 2>&1 | head -1
javac -version 2>&1
rustc --version
pypy3 --version 2>&1 | tr '\n' ' '; echo
python3 --version
python3 -c "import matplotlib; print('matplotlib', matplotlib.__version__)" 2>/dev/null || echo "matplotlib: NO (summarise.py makes no plots)"
/usr/bin/time --version 2>&1 | head -1
perf --version 2>&1 | head -1
vcgencmd version 2>&1 | head -1
echo "kernel: $(uname -r)"
echo "governor: $(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null)"
echo "frequencies: $(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_available_frequencies 2>/dev/null)"
echo "perf_event_paranoid: $(cat /proc/sys/kernel/perf_event_paranoid)"

echo
echo "=== checks"
if perf stat -x, -e cycles,instructions -- true 2>&1 | grep -q cycles; then
  echo "perf counts: ok"
else
  echo "perf cannot count: try  sudo sysctl kernel.perf_event_paranoid=1"
fi
vcgencmd pmic_read_adc | grep -q VDD_CORE && echo "power rails: ok" || echo "power rails: vcgencmd pmic_read_adc gives no VDD_CORE"
sudo -n true 2>/dev/null && echo "sudo without a password: ok" || \
  echo "sudo asks for a password: run 'sudo -v' before each run.py session (it sets the governor)"
echo
echo "next: python3 bench/lang/check.py   (every version gives the right answer)"
