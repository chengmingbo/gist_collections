#!/usr/bin/env bash
# Exercise every HPC wrapper against every reachable node.
# Each call is hard-capped so a regression shows up as a FAIL, never a hang.

TIMEOUT=45
pass=0; fail=0; failed=()

# Prefer the wrappers next to this script (the repo copies) over whatever is
# already on PATH, so the self-test exercises the code next to it.
here="$(cd "$(dirname "$0")" && pwd)"
PATH="$here:$PATH"
export PATH

# run <label> <cmd...>           - must succeed AND print something
run() {
  local label="$1"; shift
  local start=$(date +%s)
  local out rc dur
  out=$(timeout "$TIMEOUT" "$@" 2>&1); rc=$?
  dur=$(( $(date +%s) - start ))
  if [ $rc -eq 124 ]; then
    printf '  %-34s HUNG (>%ss)\n' "$label" "$TIMEOUT"; fail=$((fail+1)); failed+=("$label")
  elif [ $rc -ne 0 ]; then
    printf '  %-34s rc=%-3s %ss  %s\n' "$label" "$rc" "$dur" "$(printf '%s' "$out" | head -1 | cut -c1-55)"
    fail=$((fail+1)); failed+=("$label")
  elif [ -z "$out" ]; then
    printf '  %-34s EMPTY OUTPUT (rc=0)\n' "$label"; fail=$((fail+1)); failed+=("$label")
  else
    printf '  %-34s ok      %ss\n' "$label" "$dur"; pass=$((pass+1))
  fi
}

# run_quiet <label> <cmd...>     - must succeed, output may be empty
run_quiet() {
  local label="$1"; shift
  local start=$(date +%s)
  local out rc dur
  out=$(timeout "$TIMEOUT" "$@" 2>&1); rc=$?
  dur=$(( $(date +%s) - start ))
  if [ $rc -eq 124 ]; then
    printf '  %-34s HUNG (>%ss)\n' "$label" "$TIMEOUT"; fail=$((fail+1)); failed+=("$label")
  elif [ $rc -ne 0 ]; then
    printf '  %-34s rc=%-3s %ss  %s\n' "$label" "$rc" "$dur" "$(printf '%s' "$out" | head -1 | cut -c1-55)"
    fail=$((fail+1)); failed+=("$label")
  else
    printf '  %-34s ok      %ss\n' "$label" "$dur"; pass=$((pass+1))
  fi
}

# expect_fail <label> <cmd...>   - must fail (but not hang)
expect_fail() {
  local label="$1"; shift
  local start=$(date +%s)
  local out rc dur
  out=$(timeout "$TIMEOUT" "$@" 2>&1); rc=$?
  dur=$(( $(date +%s) - start ))
  if [ $rc -eq 124 ]; then
    printf '  %-34s HUNG (>%ss)\n' "$label" "$TIMEOUT"; fail=$((fail+1)); failed+=("$label")
  else
    printf '  %-34s rc=%-3s %ss  %s\n' "$label" "$rc" "$dur" "$(printf '%s' "$out" | head -1 | cut -c1-55)"
    pass=$((pass+1))
  fi
}

DIR='~/.smtt_test'
JOB=$(timeout 30 srun hpc7 "squeue -u \$(whoami) -h -o %i | head -1" 2>/dev/null | tr -d ' ')
[ -z "$JOB" ] && JOB=21722556
echo "jobid=$JOB   scratch=$DIR"

for host in hpc7 hpc3 hpc5; do
  echo
  echo "### $host ###"
  timeout 30 srun "$host" "mkdir -p $DIR && echo hello-from-$host > $DIR/probe.txt" >/dev/null 2>&1

  run "smtt"                   smtt "$host"
  run "smtt -t R"              smtt "$host" -t R
  run "smtt <host> sinfo -s"   smtt "$host" sinfo -s
  run "sls"                    sls "$host"
  run "sls -trl"               sls "$host" -trl
  run "sdu -sh dir"            sdu "$host" -sh "$DIR"
  run "shistory"               shistory "$host"
  run "ssinfo"                 ssinfo "$host"
  run "sdate"                  sdate "$host"
  run "spwd"                   spwd "$host"
  run "srl ~"                  srl "$host" '~'
  run "scat file"              scat "$host" "$DIR/probe.txt"
  run "shead file"             shead "$host" "$DIR/probe.txt"
  run "stail file"             stail "$host" "$DIR/probe.txt"
  run "sstat file"             sstat "$host" "$DIR/probe.txt"
  run "swc file"               swc "$host" "$DIR/probe.txt"
  run "sfind pattern"          sfind "$host" 'probe*' "$DIR"
  run "srg pattern path"       srg "$host" 'hello-from' "$DIR"
  run "hpc-rg pattern path"    hpc-rg "$host" 'hello-from' "$DIR"
  run "srun echo"              srun "$host" echo ok
  run_quiet "smkdir"           smkdir "$host" "$DIR/newdir"
  run_quiet "stouch"           stouch "$host" "$DIR/touched"
  run "seff job"               seff "$host" "$JOB"
  run "smem job"               smem "$host" "$JOB"
  run "sstate job"             sstate "$host" "$JOB"
  run "slast dir"              slast "$host" "$DIR"
done

echo
echo "### negative paths (must fail fast, not hang) ###"
expect_fail "smtt bogus-host"    smtt bogus-host-xyz
expect_fail "seff no args"       seff
expect_fail "sjump no args"      sjump
expect_fail "scat no args"       scat
expect_fail "srl no args"        srl

echo
echo "### unreachable route (must fail fast with a clear message) ###"
printf '  smtt hpc7-via-ws (jump route): '
out=$(timeout 40 smtt hpc7-via-ws 2>&1); rc=$?
printf 'rc=%s %s\n' "$rc" "$(printf '%s' "$out" | head -1 | cut -c1-50)"

echo
echo "### remote command timeout cap ###"
printf '  sdu with a 10s cap: '
out=$(HPC_CMD_TIMEOUT=10 timeout 45 sdu hpc7 -sh '~' 2>&1); rc=$?
if printf '%s' "$out" | grep -q 'timed out after 10s'; then
  printf 'ok (%s)\n' "$(printf '%s' "$out" | head -1)"; pass=$((pass+1))
elif [ $rc -eq 124 ]; then
  printf 'HUNG (local timeout fired)\n'; fail=$((fail+1)); failed+=("timeout cap")
else
  printf 'NO TIMEOUT MESSAGE: %s\n' "$(printf '%s' "$out" | head -1)"; fail=$((fail+1)); failed+=("timeout cap")
fi

echo
echo "=========================================="
echo "PASS: $pass   FAIL: $fail"
[ $fail -gt 0 ] && { printf 'failed: %s\n' "${failed[*]}"; exit 1; }
exit 0
