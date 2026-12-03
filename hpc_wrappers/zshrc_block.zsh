# --- remote HPC helpers -----------------------------------------------------
# The implementations live in ~/.local/bin so they work in bash as well as zsh
# (a function defined in ~/.zshrc is invisible to bash). These wrappers just
# call the scripts, so the commands keep working if ~/.local/bin is off PATH.
#
#   smtt                # squeue -u <user> on hpc7  (same as remote `mtt`)
#   smtt -t R           # squeue -u <user> -t R
#   smtt hpc3           # same, on another node
#   smtt hpc7 sinfo -s  # any command, run remotely
#   sls [-flags] [dir]  # ls on hpc7            srl <path>    # readlink -f
#   sdu [-flags] [dir]  # du on hpc7           scat/stail/shead/swc/sstat <file>
#   srg <pat> [path]    # grep on hpc7         sfind <pat> [path]  # find
#   smkdir/stouch <p>   # create dirs/files    spwd / sdate / ssinfo
#   shistory [days]     # sacct job history    seff/smem/sstate <jobid>
#   sjump / sj <name>   # resolve a remote dir shortcut to its real path
#   slast <dir>         # newest file in a remote dir
#   stailflast <dir>    # follow the newest file in a remote dir
#   srun <cmd>          # run any command remotely
#   hpc-rg <pat> [path] # ripgrep (or grep) on the cluster
#   hpcping [host]      # check which route to a node works
for _hpc_cmd in smtt sls srl sdu scat stail shead srg sfind sstat swc smkdir \
                stouch spwd sdate ssinfo seff smem sstate shistory slast \
                stailflast srun sjump sj hpc-rg hpcping; do
  eval "$_hpc_cmd() { \"\$HOME/.local/bin/$_hpc_cmd\" \"\$@\"; }"
done
unset _hpc_cmd
