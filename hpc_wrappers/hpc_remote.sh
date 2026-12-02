# Shared helpers for the remote-HPC wrappers: smtt / sls / srl / sdu / shistory
# and friends. Sourced by the executable wrappers in ~/.local/bin.
# Written for bash (the wrappers are bash scripts); the wrappers themselves
# work from any shell because ~/.local/bin is on PATH.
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

: "${HPC_DEFAULT_HOST:=hpc7}"
: "${HPC_RSH:=ssh}"

# Do not let the local shell glob/split the remote paths we forward.
set -f

# hpc_is_host <word> -> 0 if the word looks like a cluster host name
hpc_is_host() {
  case "$1" in
    hpc | hpc[0-9]* | ws | cluster | cluster[0-9]* | gcluster) return 0 ;;
    *) return 1 ;;
  esac
}

# hpc_run <host> <remote-command-string> [extra remote args...]
# Every remote command gets the slurm environment first, so that
# squeue/sinfo/sacct/sbatch work no matter how the remote shell was started.
hpc_run() {
  local host="$1" cmd="$2"
  shift 2
  "$HPC_RSH" -o BatchMode=yes -o ConnectTimeout=20 -o LogLevel=ERROR "$host" \
    'if [ -f /etc/profile.d/slurm.sh ]; then . /etc/profile.d/slurm.sh; fi; export PATH="$HOME/.local/bin:$PATH"; '"$cmd" "$@"
}

# hpc_run_tty <host> <remote-command-string> [extra remote args...]
# Same, but with a pseudo-terminal, for commands that stream or open an editor.
hpc_run_tty() {
  local host="$1" cmd="$2"
  shift 2
  "$HPC_RSH" -t -o BatchMode=yes -o ConnectTimeout=20 -o LogLevel=ERROR "$host" \
    'if [ -f /etc/profile.d/slurm.sh ]; then . /etc/profile.d/slurm.sh; fi; export PATH="$HOME/.local/bin:$PATH"; '"$cmd" "$@"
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

# hpc_quote <word>... -> shell-quoted, space separated (safe for remote paths)
hpc_quote() {
  local out="" a
  for a in "$@"; do
    out="$out $(printf '%q' "$a")"
  done
  printf '%s' "${out# }"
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
  [ $# -gt 0 ] && args="$(hpc_quote "$@")"
  hpc_run "$host" \
    'eval "$(sed -n "/^[A-Za-z_][A-Za-z0-9_]* *() *{/,/^}/p" ~/.zshrc)" 2>/dev/null; if type '"$fn"' >/dev/null 2>&1; then '"$fn"' '"$args"'; else echo "remote function '"$fn"' not found" >&2; exit 127; fi'
}

# hpc_run_fn_tty <host> <function-name> [args...] -- with a pseudo-terminal
hpc_run_fn_tty() {
  local host="$1" fn="$2"
  shift 2
  local args=""
  [ $# -gt 0 ] && args="$(hpc_quote "$@")"
  hpc_run_tty "$host" \
    'eval "$(sed -n "/^[A-Za-z_][A-Za-z0-9_]* *() *{/,/^}/p" ~/.zshrc)" 2>/dev/null; if type '"$fn"' >/dev/null 2>&1; then '"$fn"' '"$args"'; else echo "remote function '"$fn"' not found" >&2; exit 127; fi'
}
