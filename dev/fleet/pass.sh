#!/bin/bash
# One package of the metadata pass: fresh clone with tags, pass.R, a summary.
# Nothing is committed or pushed here; the commit and the push are a separate
# step after the summary was read.
#   bash pass.sh <package> <work dir>
set -u
pkg="$1"; work="$2"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$work/clones" "$work/out"
rm -rf "$work/clones/$pkg"
git clone -q "https://github.com/openwashdata/$pkg.git" "$work/clones/$pkg" || { echo "$pkg: clone failed"; exit 1; }
Rscript "$here/pass.R" "$work/clones/$pkg" "$here/inputs.csv" "$work/out" > "$work/out/$pkg.log" 2>&1
status=$?
echo "$pkg: pass.R exit $status (0 done, 2 set aside, other: see $work/out/$pkg.log)"
git -C "$work/clones/$pkg" status --short
exit $status
