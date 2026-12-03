# hpc_wrappers

Local wrappers that run commands on the HPC cluster (hpc7 / hpc3 / hpc5) and
print the output in the local terminal.

They replace the manual chain

```
ssh7  ->  zsh  ->  mtt          # squeue -u <user> on the cluster
```

with a single local command, e.g. `smtt`.

## Why a wrapper is needed

Two things only exist inside the remote login shell:

1. **Slurm binaries.** `squeue`, `sinfo`, `sacct`, `sbatch` live in
   `/opt/slurm-*/bin` and are put on `PATH` by `/etc/profile.d/slurm.sh`, which
   is sourced by the remote *login* shell. A plain `ssh host cmd` is **not** a
   login shell, so Slurm is invisible there (`squeue: command not found`).
2. **`mtt`.** It is the script `~/.local/bin/mtt` (a python script running
   `squeue -u <user>`); `~/.local/bin` is added to `PATH` by the remote
   `~/.zshrc`.

The wrappers therefore source the slurm environment explicitly instead of
starting an interactive zsh. That also keeps the oh-my-zsh / keychain startup
noise out of the captured output.

Remote shell functions defined in the remote `~/.zshrc` (`seff_like`, `smem_`,
`sstate_`, `shistory_`, `lsflast_`, `tailflast_`) are **extracted from that
file and evaluated**, so the local command always follows the remote
implementation instead of duplicating it.

## Reliability

A wrapper must never hang. Three things used to make `smtt` and friends "always
time out", and each is now handled by the shared library:

1. **A pinned, dead route.** The nodes are reached through one dispatcher
   (`172.18.18.11`) with the target node encoded in the login name. Which route
   works depends on the network the laptop is on: the direct route needs the
   VPN to `172.18.18.0/24`, the jump through the `ws` workstation needs `ws`
   to have a route to the cluster. Rather than hard-coding one of them, the
   library **tries each route in turn** and uses whichever answers. A dead
   route costs one connect timeout, not the whole call.
2. **SSH multiplexing.** The dispatcher forwards only the **first** SSH session
   of a TCP connection. A second session over the same `ControlMaster` is
   refused (`Session open refused by peer`) and the command then returns
   **empty output with exit status 0** — indistinguishable from a hang. So
   multiplexing is deliberately **not** used; a plain connection costs ~0.3 s.
3. **No time cap.** A wedged `squeue` used to block the wrapper forever. The
   remote command now runs under `timeout -k 5`, and a local watchdog kills
   `ssh` if the session itself wedges.

On top of that the library closes stdin (`-n`), probes the connection with
`ServerAliveInterval`/`ServerAliveCountMax`, propagates the remote exit
status, and prints a clear diagnostic when no route works.

### SSH configuration

The wrappers use your `~/.ssh/config` entries for `hpc7` / `hpc3` / `hpc5`.
Two settings matter:

- **Do not** enable `ControlMaster` for them (see the dispatcher note above).
- The route may be a `ProxyJump`, but it has to be one that actually reaches
  the dispatcher — check with `hpcping hpc7`, which prints the resolved
  settings and tries every route.

### Tunables

Override by exporting before calling a wrapper:

| Variable | Default | Meaning |
|---|---|---|
| `HPC_DEFAULT_HOST` | `hpc7` | host used when none is given |
| `HPC_RSH` | `ssh` | ssh binary to use |
| `HPC_CONNECT_TIMEOUT` | `15` | seconds to wait for the connection |
| `HPC_CMD_TIMEOUT` | `300` | seconds the remote command may run |
| `HPC_ALIVE_INTERVAL` | `10` | seconds between keepalive probes |
| `HPC_ALIVE_COUNT` | `3` | missed probes before giving up |
| `HPC_JUMP_HOST` | `ws` | fallback jump host |

## Install

```sh
./install.sh
```

That copies the wrappers to `~/.local/bin`, the shared library to
`~/.config/hpc_remote.sh`, and adds the zsh wrapper functions to `~/.zshrc`
(bash needs nothing extra: `~/.local/bin` is already on `PATH`).

## Commands

| Command | Remote equivalent | Example |
|---|---|---|
| `smtt` | `mtt` → `squeue -u <user>` | `smtt -t R` |
| `sls` | `ls` | `sls -trl /path` |
| `srl` | `readlink -f` | `srl /path/file` |
| `sdu` | `du` | `sdu -sh /path` |
| `scat` | `cat` | `scat slurm-123.out` |
| `stail` | `tail` | `stail -n 100 file`, `stail -f log` |
| `shead` | `head` | `shead -n 20 file` |
| `swc` | `wc` | `swc -l file` |
| `sstat` | `stat` | `sstat file` |
| `srg` | `grep -rn` | `srg "MACS" /path` |
| `sfind` | `find` | `sfind "*.fastq.gz" /data` |
| `smkdir` | `mkdir -p` | `smkdir /path/new` |
| `stouch` | `touch` | `stouch /path/marker` |
| `spwd` | `pwd` | |
| `sdate` | `hostname; date; uptime` | |
| `ssinfo` | `sinfo` | `ssinfo -p <partition>` |
| `seff` | `seff_like` | `seff <jobid>` |
| `smem` | `smem_` | `smem <jobid>` |
| `sstate` | `sstate_` | `sstate <jobid>` |
| `shistory` | `shistory_` (`sacct`) | `shistory 7` |
| `sjump`, `sj` | autojump `j` | `sj logs` |
| `slast` | `lsflast_` | `slast logs` |
| `stailflast` | `tailflast_` | `stailflast logs` |
| `srun` | any command | `srun sbatch job.sh` |
| `hpc-rg` | `rg` (falls back to `grep -rn`) | `hpc-rg "TODO" /path` |
| `hpcping` | connectivity check | `hpcping hpc7` |

### Conventions

- The **first bare word** is treated as a host name when it looks like one
  (`hpc7`, `hpc3`, `hpc5`, `ws`, `cluster*`); everything else is an operand.
  `sls hpc3 /path` works.
- **Flags are forwarded** to the remote command: `sls -trl`, `sdu -sh`,
  `smtt -t R`, `srg -l "pattern" /path`.
- `smtt` is the one exception: with an explicit host its bare words are a
  remote command (`smtt hpc7 sinfo -s`); without a host they are extra
  arguments for `squeue` (`smtt -t R`). `-t` keeps the state list that follows
  it, so `smtt hpc3 -t R` filters on running jobs instead of trying to run
  `R -t` on the node.
- `sjump`/`sj` performs the jump in a throw-away remote shell and prints the
  directory resolved with `readlink -f`, i.e. the real path, not a symlinked
  one. `sjump --complete <pattern>` lists every match.
- `srun` passes everything after the host through to the remote shell
  verbatim: `srun hpc3 nvidia-smi`.

## Self-test

`hpc_selftest.sh` exercises every wrapper against every reachable node, with a
hard cap on each call so a regression shows up as a failure instead of a
hang:

```sh
./hpc_selftest.sh
```

It creates a scratch directory (`~/.smtt_test`) in the remote home and removes
nothing else.

## Requirements

- SSH access to the cluster (the wrappers use the `hpc7` / `hpc3` / `hpc5`
  entries of your `~/.ssh/config`).
- The remote user must have the slurm environment in
  `/etc/profile.d/slurm.sh` and the helper functions in `~/.zshrc`.
