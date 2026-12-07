#!/bin/bash
# usage: exp/probe.sh <leg> <variant> <cxx> [extra compiler flags...]
# Run from the repo root AFTER ci-tests/build-spike (needs ./install and ./build/spike/install-hdrs-list.h).
# Compiles every installed header ALONE (one "#include <hdr>" per TU, fed on stdin),
# -std=c++2a -fsyntax-only, and records PASS/FAIL + first error line.
# bash 3.2 compatible (macOS runners).
set -u
LEG=$1; VARIANT=$2; CXX=$3; shift 3
FLAGS="$*"
ROOT=$PWD
INSTALL=$ROOT/install
BUILD=$ROOT/build
OUT=$ROOT/probe-out
mkdir -p "$OUT/err"
MAN=$BUILD/spike/install-hdrs-list.h
now() { python3 -c 'import time;print("%.3f" % time.time())'; }

# ---- environment evidence -------------------------------------------------
{
  echo "leg=$LEG variant=$VARIANT cxx=$CXX flags=[$FLAGS]"
  echo "ImageOS=${ImageOS:-} ImageVersion=${ImageVersion:-}"
  echo "uname: $(uname -a)"
  [ -f /etc/os-release ] && grep -E '^(PRETTY_NAME|VERSION)=' /etc/os-release
  command -v sw_vers >/dev/null 2>&1 && sw_vers
  echo "--- $CXX --version"; $CXX --version
  echo "--- which $CXX: $(command -v $CXX) -> $(readlink -f "$(command -v $CXX)" 2>/dev/null || true)"
  echo "--- g++ --version (default g++, used by the combined control)"; g++ --version
  echo "--- c++ --version"; c++ --version
  echo "--- stdlib actually used by '$CXX $FLAGS':"
  echo '#include <vector>' | $CXX $FLAGS -std=c++2a -x c++ -dM -E - 2>&1 | grep -E '_LIBCPP_VERSION|__GLIBCXX__|_GLIBCXX_RELEASE' || echo "(no stdlib version macro found)"
  echo "--- include search path of '$CXX $FLAGS':"
  echo | $CXX $FLAGS -std=c++2a -x c++ -E -v - 2>&1 >/dev/null | sed -n '/#include <...> search starts here/,/End of search list/p'
  echo "--- spike commit: $(git rev-parse HEAD)"; git log --oneline -3
  echo "--- cpu: $(nproc 2>/dev/null || sysctl -n hw.ncpu)"
} > "$OUT/env.txt" 2>&1

# ---- header list ----------------------------------------------------------
sed -n 's/^#include <\(.*\)>$/\1/p' "$MAN" | sort -u > "$OUT/manifest.txt"
( cd "$INSTALL/include" && find . -type f | sed 's|^\./||' | sort -u ) > "$OUT/tree.txt"
sort -u "$OUT/manifest.txt" "$OUT/tree.txt" > "$OUT/all.txt"
comm -13 "$OUT/manifest.txt" "$OUT/tree.txt" > "$OUT/only-in-tree.txt"
comm -23 "$OUT/manifest.txt" "$OUT/tree.txt" > "$OUT/only-in-manifest.txt"
grep -vE '\.(h|hpp)$' "$OUT/all.txt" > "$OUT/nonheader-files.txt" || true
NMAN=$(wc -l < "$OUT/manifest.txt" | tr -d ' ')
NTREE=$(wc -l < "$OUT/tree.txt" | tr -d ' ')
NALL=$(wc -l < "$OUT/all.txt" | tr -d ' ')
NMANRAW=$(wc -l < "$MAN" | tr -d ' ')

# ---- per-header standalone compile -----------------------------------------
printf 'leg\tvariant\theader\tsrc\tstatus\trc\tfirst_error\n' > "$OUT/results.tsv"
T0=$(now)
while IFS= read -r h; do
  [ -z "$h" ] && continue
  f=$(echo "$h" | tr '/' '_')
  if   grep -qxF -- "$h" "$OUT/manifest.txt" && grep -qxF -- "$h" "$OUT/tree.txt"; then src=both
  elif grep -qxF -- "$h" "$OUT/manifest.txt"; then src=manifest-only
  else src=tree-only; fi
  echo "#include <$h>" | $CXX $FLAGS -std=c++2a -fsyntax-only -x c++ - -I"$INSTALL/include" > "$OUT/err/$f.txt" 2>&1
  rc=$?
  if [ $rc -eq 0 ]; then
    st=PASS; fe=""
  else
    st=FAIL
    fe=$(grep -m1 -E 'error' "$OUT/err/$f.txt" | sed -e "s|$INSTALL/include/||g" | tr '\t' ' ' | cut -c1-300)
    [ -z "$fe" ] && fe=$(grep -m1 . "$OUT/err/$f.txt" | tr '\t' ' ' | cut -c1-300)
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$LEG" "$VARIANT" "$h" "$src" "$st" "$rc" "$fe" >> "$OUT/results.tsv"
done < "$OUT/all.txt"
T1=$(now)
PROBE_SECS=$(python3 -c "print('%.2f' % ($T1 - $T0))")

# ---- control: the existing combined check, exactly as ci-tests/test-spike does ----
g++ -std=c++2a -I"$INSTALL/include" -L"$INSTALL/lib" "$ROOT/ci-tests/testlib.cc" -lriscv -o /dev/null -include "$BUILD/spike/install-hdrs-list.h" > "$OUT/control-combined-gxx.log" 2>&1
CTRL_RC=$?
# same combined TU but with this leg's compiler/stdlib, syntax-only (no link, libriscv was built with the default compiler)
$CXX $FLAGS -std=c++2a -fsyntax-only -I"$INSTALL/include" "$ROOT/ci-tests/testlib.cc" -include "$BUILD/spike/install-hdrs-list.h" > "$OUT/control-combined-cxx.log" 2>&1
CTRL2_RC=$?

NPASS=$(awk -F'\t' 'NR>1 && $5=="PASS"' "$OUT/results.tsv" | wc -l | tr -d ' ')
NFAIL=$(awk -F'\t' 'NR>1 && $5=="FAIL"' "$OUT/results.tsv" | wc -l | tr -d ' ')
awk -F'\t' 'NR>1 && $5=="FAIL"{print $3}' "$OUT/results.tsv" > "$OUT/failing-headers.txt"

{
  echo "leg=$LEG variant=$VARIANT cxx=$CXX flags=[$FLAGS]"
  echo "manifest_lines_raw=$NMANRAW manifest_unique=$NMAN tree_files=$NTREE union=$NALL"
  echo "probed=$((NPASS+NFAIL)) pass=$NPASS fail=$NFAIL probe_loop_seconds=$PROBE_SECS"
  echo "control_combined_gxx_exit=$CTRL_RC (g++ -std=c++2a ... testlib.cc -lriscv -o /dev/null -include install-hdrs-list.h, as in ci-tests/test-spike)"
  echo "control_combined_cxx_syntaxonly_exit=$CTRL2_RC ($CXX $FLAGS, same combined TU, -fsyntax-only)"
} | tee "$OUT/summary.txt"

# ---- GitHub step summary ----------------------------------------------------
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### $LEG / $VARIANT"
    echo
    echo "- compiler: \`$($CXX --version | head -1)\` flags: \`$FLAGS\` -std=c++2a"
    echo "- runner image: \`${ImageOS:-?} ${ImageVersion:-?}\`"
    echo "- headers: manifest lines $NMANRAW (unique $NMAN), files under install/include $NTREE, union probed $NALL"
    echo "- standalone probe: **$NPASS pass / $NFAIL fail** in ${PROBE_SECS}s"
    echo "- control, combined check as in test-spike (g++ ... -include install-hdrs-list.h): exit **$CTRL_RC**"
    echo "- control, combined TU with \`$CXX $FLAGS\` -fsyntax-only: exit **$CTRL2_RC**"
    if [ -s "$OUT/only-in-tree.txt" ]; then echo "- only in install tree (not in manifest): \`$(tr '\n' ' ' < "$OUT/only-in-tree.txt")\`"; fi
    if [ -s "$OUT/only-in-manifest.txt" ]; then echo "- only in manifest (not in tree, path-spelling differences): \`$(tr '\n' ' ' < "$OUT/only-in-manifest.txt")\`"; fi
    echo
    if [ "$NFAIL" -gt 0 ]; then
      echo "| header | src | first error |"
      echo "|---|---|---|"
      awk -F'\t' 'NR>1 && $5=="FAIL"{gsub(/\|/,"\\|",$7); printf "| `%s` | %s | `%s` |\n",$3,$4,$7}' "$OUT/results.tsv"
    else
      echo "_no standalone failures_"
    fi
    echo
  } >> "$GITHUB_STEP_SUMMARY"
fi
exit 0
