#!/bin/bash
# Run in place, writing new logs only in a temporary folder.
set -euo pipefail
cd "$(dirname "$0")"
base="$PWD"
labs="${1:-$base/../Level Lab 120 - iPad}"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
do_check() {
 name=$1; expected=$2;shift 2
 python3 -B "$@" > "$temp/$name.log"
 diff -u "$expected" "$temp/$name.log" || { echo "Differences in $name. Check printed decimal formatting and Python version.";exit 1; }
 echo "$name passed"
}
cd "$base/Proof"
do_check four check.log check.py tables
do_check six six.log six.py ../Kernels/binary.csv
cd "$base/Kernels"
do_check convex positive.log positive.py
do_check nearby nearbyFast.log nearby.py
do_check second cross_free.log cross_free.py
cd "$base/Transforms"
do_check free check_free.log check_free.py
do_check rebase rebase.log rebase.py
cd "$base/Systems"
if [[ -f "$labs/Research/bank.csv" ]];then
 do_check patches certify.log certify.py "$labs"
 if [[ -d "$labs/Research/Results" ]]; then
  cd "$temp"
  do_check timings "$base/Systems/audit.log" "$base/Systems/audit.py" "$labs"
 fi
else
 echo 'To check hardware logs and six-field storage, pass the original iPad lab folder as argument 1.'
fi
