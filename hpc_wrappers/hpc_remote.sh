# Shared helpers for the remote-HPC wrappers: smtt / sls / srl / sdu / shistory
# and friends. Sourced by the executable wrappers in ~/.local/bin.
# Written for bash 3.2 (the bash that ships with macOS).
#
# Why a wrapper is needed at all:
#   * The Slurm binaries (squeue/sinfo/sacct/sbatch) live in /opt/slurm-*/bin
#     and are only put on PATH by /etc/profile.d/slurm.sh, which the remote
#     *login* shell sources. `ssh host cmd` runs a NON-login shell, so Slurm is
#     invisible there.
#   * `mtt` is the script ~/.local/bin/mtt (a python script running
#     `squeue -u <user>`); ~/.local/bin is added to PATH by the remote
#     ~/.zshrc.
# We therefore source the slurm env by hand instead of starting an interactive
# zsh, which also keeps the oh-my-zsh / keychain startup noise out of the
# captured output.
#
# Why the calls used to hang and then "always time out":
#   * The route was pinned in ~/.ssh/config. hpc7 went through `ProxyJump ws`,
#     but the ws workstation cannot reach 172.18.18.11 while the laptop's own
#     VPN route to 172.18.18.0/24 can - so every hpc7 call burned the whole
#     connect timeout on a dead jump and then gave up.
#   * ssh had no keepalive and no stdin redirect, so a half-open connection or
#     a remote command waiting on stdin could block forever.
#   * The remote command had no time cap, so a wedged squeue blocked the
#     wrapper indefinitely.
# Now every route is tried in turn, the connection is probed with
# ServerAlive*, stdin is closed, the remote command runs under `timeout`, and
# a local watchdog is the last line of defence.
#
# NOTE on multiplexing: ssh ControlMaster is deliberately NOT used. The
# cluster dispatcher at 172.18.18.11 forwards only the FIRST ssh session of a
# TCP connection, so a second session over the same master is refused
# ("Session open refused by peer") and the command then returns empty output
# with exit status 0 - indistinguishable from a hang. A plain connection
# costs ~0.3 s, which is the cheaper trade.
#
# Tunables (override by exporting them before calling a wrapper):
#   HPC_DEFAULT_HOST     host used when none is given        (hpc7)
#   HPC_RSH              ssh binary to use                   (ssh)
#   HPC_CONNECT_TIMEOUT  seconds to wait for the connection   (15)
#   HPC_CMD_TIMEOUT      seconds the remote command may run   (300)
#   HPC_ALIVE_INTERVAL   seconds between keepalive probes     (10)
#   HPC_ALIVE_COUNT      missed probes before giving up      (3)
#   HPC_JUMP_HOST        fallback jump host                  (ws)

: "${HPC_DEFAULT_HOST:=hpc7}"
: "${HPC_RSH:=ssh}"
: "${HPC_CONNECT_TIMEOUT:=15}"
: "${HPC_CMD_TIMEOUT:=300}"
: "${HPC_ALIVE_INTERVAL:=10}"
: "${HPC_ALIVE_COUNT:=3}"
: "${HPC_JUMP_HOST:=ws}"

# Do not let the local shell glob/split the remote paths we forward.
set -f

# hpc_prog -> name of the wrapper that sourced this library
hpc_prog() { printf '%s' "${0##*/}"; }

# hpc_is_host <word> -> 0 if the word looks like a cluster host name
hpc_is_host() {
  case "$1" in
    hpc | hpc[0-9]* | ws | cluster | cluster[0-9]* | gcluster) return 0 ;;
    *) return 1 ;;
  esac
}

# hpc_shq <string> -> the string single-quoted for a remote shell
hpc_shq() {
  local q
  q=$(printf '%s' "$1" | sed "s/'/'\\\\''/g")
  printf "'%s'" "$q"
}

# hpc_quote <word>... -> shell-quoted, space separated (safe for remote paths)
hpc_quote() {
  local out="" a
  for a in "$@"; do
    out="$out $(printf '%q' "$a")"
  done
  printf '%s' "${out# }"
}

# hpc_routes <host> -> one ssh option-set per line, tried in that order.
#
# The nodes are reached through the same address (172.18.18.11) with the
# target node encoded in the login name. Which route works depends on the
# network the laptop is on:
#   * the direct route works when the VPN to 172.18.18.0/24 is up;
#   * the jump through the ws workstation works when the VPN is down but ws
#     still has a route to the cluster.
# Rather than hard-coding one of them, try both and use whichever answers.
hpc_routes() {
  local host="$1"
  case "$host" in
    hpc | hpc[0-9]*)
      printf '%s\n' "-o ProxyJump=none" "-o ProxyJump=$HPC_JUMP_HOST"
      ;;
    *)
      printf '%s\n' "-o ProxyJump=none"
      ;;
  esac
}

# hpc_remote_script <command> -> the shell snippet that runs on the remote host
hpc_remote_script() {
  printf '%s' 'if [ -f /etc/profile.d/slurm.sh ]; then . /etc/profile.d/slurm.sh; fi; export PATH="$HOME/.local/bin:$PATH"; '"$1"
}

# hpc_remote_cmd <command> <timeout> -> the full remote command string.
# With a timeout > 0 the command runs under `timeout` so a wedged remote
# process (a stuck squeue, a hung sftp) is killed instead of blocking
# forever. Exit status 124 means the command hit the cap.
#
# --kill-after escalates to SIGKILL: the cluster home is on a network
# filesystem where a process can sit in uninterruptible I/O and ignore the
# first SIGTERM for a long time.
hpc_remote_cmd() {
  local cmd="$1" t="$2"
  local q
  q=$(hpc_shq "$(hpc_remote_script "$cmd")")
  if [ "$t" -gt 0 ] 2>/dev/null; then
    printf 'if command -v timeout >/dev/null 2>&1; then timeout -k 5 %s bash -c %s; else bash -c %s; fi' \
      "$t" "$q" "$q"
  else
    printf 'bash -c %s' "$q"
  fi
}

# hpc_ssh <limit> <ssh args...>
# Runs ssh with a local watchdog. If ssh has not finished after <limit>
# seconds it is killed, so even a wedged TCP connection cannot hang the
# wrapper. Returns ssh's exit status (255 = ssh itself failed).
#
# The watchdog must not inherit stdout/stderr: it would then hold the
# caller's pipe open, and a command substitution would block long after the
# wrapper itself was gone.
hpc_ssh() {
  local limit="$1"
  shift
  if [ "$limit" -le 0 ] 2>/dev/null; then
    "$HPC_RSH" "$@"
    return $?
  fi
  "$HPC_RSH" "$@" &
  local pid=$!
  (
    n="$limit"
    while [ "$n" -gt 0 ]; do
      sleep 1
      n=$((n - 1))
      kill -0 "$pid" 2>/dev/null || exit 0
    done
    kill -TERM "$pid" 2>/dev/null
    sleep 2
    kill -KILL "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  local wd=$!
  local rc=0
  wait "$pid" || rc=$?
  kill "$wd" 2>/dev/null || true
  wait "$wd" 2>/dev/null || true
  return $rc
}

# hpc_exec <host> <remote-command> <tty:0|1> [extra remote args...]
# The workhorse: picks a route, runs the command with a hard time cap and
# returns the remote exit status.
hpc_exec() {
  local host="$1" cmd="$2" tty="$3"
  shift 3

  local extra=""
  if [ $# -gt 0 ]; then
    extra=" $(hpc_quote "$@")"
  fi

  local timeout="$HPC_CMD_TIMEOUT"
  if [ "$tty" = "1" ]; then timeout=0; fi

  local payload
  payload=$(hpc_remote_cmd "$cmd$extra" "$timeout")

  local routes="" route
  routes=$(hpc_routes "$host")
  [ -n "$routes" ] || routes="-o ProxyJump=none"

  local tried="" rc=0 first=1
  local connect_timeout="$HPC_CONNECT_TIMEOUT"

  while IFS= read -r route; do
    [ -n "$route" ] || continue
    if [ -n "$tried" ]; then tried="$tried, "; fi
    case "$route" in
      *ProxyJump=none*) tried="$tried direct" ;;
      *ProxyJump=*) tried="$tried via ${route#*ProxyJump=}" ;;
      *) tried="$tried $route" ;;
    esac

    # The first route gets the full connect timeout, later fallbacks get
    # less so a dead route does not stretch the total wait time.
    if [ "$first" -eq 1 ]; then
      first=0
    else
      connect_timeout=$((HPC_CONNECT_TIMEOUT / 2))
      if [ "$connect_timeout" -lt 5 ]; then connect_timeout=5; fi
    fi

    # ControlMaster is off on purpose - the cluster dispatcher only forwards
    # the first session of a connection. See the header note.
    local opts="-o BatchMode=yes -o ConnectTimeout=$connect_timeout -o ServerAliveInterval=$HPC_ALIVE_INTERVAL -o ServerAliveCountMax=$HPC_ALIVE_COUNT -o ControlMaster=no -o ControlPath=none -o LogLevel=ERROR"
    [ "$tty" = "1" ] || opts="$opts -n"

    # shellcheck disable=SC2086
    hpc_ssh "$((timeout + 30))" $opts $route "$host" "$payload" ${@+"$@"}
    rc=$?

    # 255 means ssh itself failed (connect/banner/auth). Anything else is the
    # remote command's own exit status, so the command did run: report it
    # instead of retrying over another route.
    if [ "$rc" -ne 255 ]; then
      if [ "$rc" -eq 124 ] && [ "$timeout" -gt 0 ]; then
        echo "$(hpc_prog): remote command timed out after ${timeout}s" >&2
      fi
      return $rc
    fi
  done <<EOF
$routes
EOF

  echo "$(hpc_prog): cannot reach $host (tried:$tried)" >&2
  echo "$(hpc_prog): check the VPN route to 172.18.18.0/24, then run 'hpcping $host'" >&2
  return 255
}

# hpc_run <host> <remote-command-string> [extra remote args...]
# Every remote command gets the slurm environment first, so that
# squeue/sinfo/sacct/sbatch work no matter how the remote shell was started.
hpc_run() {
  local host="$1" cmd="$2"
  shift 2
  hpc_exec "$host" "$cmd" 0 ${@+"$@"}
}

# hpc_run_tty <host> <remote-command-string> [extra remote args...]
# Same, but with a pseudo-terminal, for commands that stream or open an
# editor. No time cap: the caller asked for an interactive session.
hpc_run_tty() {
  local host="$1" cmd="$2"
  shift 2
  hpc_exec "$host" "$cmd" 1 ${@+"$@"}
}

# hpc_parse <default-host> "$@"
# Splits the user arguments into:
#   HPC_HOST  - cluster host (first bare word, if it looks like a host name)
#   HPC_OPTS  - flags such as -trl / -sh (space separated)
#   HPC_ARGS  - operands such as paths (space separated, order preserved)
hpc_parse() {
  local host="$1"
  shift
  local seen_positional=0 a
  HPC_OPTS=""
  HPC_ARGS=""
  HPC_HOST_GIVEN=""
  for a in "$@"; do
    case "$a" in
      -*)
        HPC_OPTS="$HPC_OPTS $a"
        ;;
      *)
        if [ "$seen_positional" -eq 0 ] && hpc_is_host "$a"; then
          host="$a"
          HPC_HOST_GIVEN="1"
        else
          HPC_ARGS="$HPC_ARGS $a"
        fi
        seen_positional=1
        ;;
    esac
  done
  HPC_OPTS="${HPC_OPTS# }"
  HPC_ARGS="${HPC_ARGS# }"
  HPC_HOST="$host"
}

# hpc_parse_argv <default-host> "$@"
# Same as hpc_parse, but also fills the bash array HPC_ARGV with the operands
# so a wrapper can address them individually (e.g. pattern vs path).
hpc_parse_argv() {
  local host="$1"
  shift
  local seen_positional=0 a
  HPC_OPTS=""
  HPC_ARGV=()
  for a in "$@"; do
    case "$a" in
      -*)
        HPC_OPTS="$HPC_OPTS $a"
        ;;
      *)
        if [ "$seen_positional" -eq 0 ] && hpc_is_host "$a"; then
          host="$a"
        else
          HPC_ARGV[${#HPC_ARGV[@]}]="$a"
        fi
        seen_positional=1
        ;;
    esac
  done
  HPC_OPTS="${HPC_OPTS# }"
  HPC_HOST="$host"
}

# hpc_run_fn <host> <function-name> [args...]
# Runs a shell function defined in the remote ~/.zshrc (e.g. seff_like, smem_,
# shistory_) by extracting it from the remote file and evaluating it in a
# plain non-interactive shell. This keeps the local wrapper in sync with the
# remote implementation instead of duplicating it, and avoids the oh-my-zsh /
# keychain startup noise of `zsh -ic`.
#
# ALL top-level functions are extracted, not just the requested one, because
# they call each other (smem_ calls seff_like, multitailflast_ calls
# tailflast_, ...).
hpc_run_fn() {
  local host="$1" fn="$2"
  shift 2
  local args=""
  if [ $# -gt 0 ]; then args="$(hpc_quote "$@")"; fi
  hpc_run "$host" \
    'eval "$(sed -n "/^[A-Za-z_][A-Za-z0-9_]* *() *{/,/^}/p" ~/.zshrc)" 2>/dev/null; if type '"$fn"' >/dev/null 2>&1; then '"$fn"' '"$args"'; else echo "remote function '"$fn"' not found" >&2; exit 127; fi'
}

# hpc_run_fn_tty <host> <function-name> [args...] -- with a pseudo-terminal
hpc_run_fn_tty() {
  local host="$1" fn="$2"
  shift 2
  local args=""
  if [ $# -gt 0 ]; then args="$(hpc_quote "$@")"; fi
  hpc_run_tty "$host" \
    'eval "$(sed -n "/^[A-Za-z_][A-Za-z0-9_]* *() *{/,/^}/p" ~/.zshrc)" 2>/dev/null; if type '"$fn"' >/dev/null 2>&1; then '"$fn"' '"$args"'; else echo "remote function '"$fn"' not found" >&2; exit 127; fi'
}

# hpc_doctor <host> -> report which routes to a host work.
hpc_doctor() {
  local host="$1"
  echo "== $host =="
  echo "-- resolved ssh config --"
  "$HPC_RSH" -G "$host" 2>/dev/null |
    grep -Ei '^(hostname|user|port|proxyjump|proxycommand|controlmaster|controlpath|controlpersist) ' |
    sed 's/^/   /'
  echo "-- routes --"
  local route
  while IFS= read -r route; do
    [ -n "$route" ] || continue
    local label="route"
    case "$route" in
      *ProxyJump=none*) label="direct" ;;
      *ProxyJump=*) label="via ${route#*ProxyJump=}" ;;
    esac
    printf '   [%-12s] ' "$label"
    local out
    if out=$("$HPC_RSH" -o BatchMode=yes -o "ConnectTimeout=$HPC_CONNECT_TIMEOUT" \
      -o ServerAliveInterval=$HPC_ALIVE_INTERVAL -o ServerAliveCountMax=$HPC_ALIVE_COUNT \
      -o LogLevel=ERROR -n $route "$host" 'echo ok' 2>&1); then
      echo "OK"
    else
      echo "FAIL: $(printf '%s' "$out" | tail -n 1)"
    fi
  done <<EOF
$(hpc_routes "$host")
EOF
}
