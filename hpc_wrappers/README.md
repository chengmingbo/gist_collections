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

### Conventions

- The **first bare word** is treated as a host name when it looks like one
  (`hpc7`, `hpc3`, `hpc5`, `ws`, `cluster*`); everything else is an operand.
  `sls hpc3 /path` works.
- **Flags are forwarded** to the remote command: `sls -trl`, `sdu -sh`,
  `smtt -t R`, `srg -l "pattern" /path`.
- `smtt` is the one exception: with an explicit host its bare words are a
  remote command (`smtt hpc7 sinfo -s`); without a host they are extra
  arguments for `squeue` (`smtt -t R`).
- `sjump`/`sj` performs the jump in a throw-away remote shell and prints the
  directory resolved with `readlink -f`, i.e. the real path, not a symlinked
  one. `sjump --complete <pattern>` lists every match.

## Requirements

- SSH access to the cluster (the wrappers use the `hpc7` / `hpc3` / `hpc5`
  entries of your `~/.ssh/config`).
- The remote user must have the slurm environment in
  `/etc/profile.d/slurm.sh` and the helper functions in `~/.zshrc`.
