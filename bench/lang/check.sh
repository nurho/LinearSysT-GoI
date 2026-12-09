#!/usr/bin/env bash
# Check every version of every bench/lang program before measuring:
# see check.py. Usage: bench/lang/check.sh [--quick] [--versions a,b,...]
set -euo pipefail
cd "$(dirname "$0")"
exec python3 check.py "$@"
