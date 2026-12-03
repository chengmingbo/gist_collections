#!/usr/bin/env bash
# Install the HPC wrappers.
#
#   ./install.sh          # install for the current user
#   ./install.sh --print  # show what would be done
#
# Installs:
#   ~/.local/bin/<command>   the wrappers (that directory is already on PATH)
#   ~/.config/hpc_remote.sh  the shared helper library
#   ~/.zshrc                 zsh wrapper functions (bash needs nothing)
set -e

here="$(cd "$(dirname "$0")" && pwd)"
bin_dir="$HOME/.local/bin"
lib_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
lib="$lib_dir/hpc_remote.sh"

commands="smtt sls srl sdu scat stail shead srg sfind sstat swc smkdir stouch spwd sdate ssinfo seff smem sstate shistory slast stailflast srun sjump sj hpc-rg hpcping"

if [ "${1:-}" = "--print" ]; then
  echo "would copy to $bin_dir: $commands"
  echo "would copy to $lib_dir/hpc_remote.sh"
  echo "would add the zsh wrapper functions to $HOME/.zshrc"
  exit 0
fi

mkdir -p "$bin_dir" "$lib_dir"

for c in $commands; do
  cp -p "$here/$c" "$bin_dir/$c"
  chmod +x "$bin_dir/$c"
done
cp -p "$here/hpc_remote.sh" "$lib"
echo "installed $(echo $commands | wc -w | tr -d ' ') commands to $bin_dir"
echo "installed $lib"

# zsh wrapper functions, so the commands work in zsh even without ~/.local/bin
# on PATH. The block lives in zshrc_block.zsh and is replaced if already
# present, so repeated installs stay idempotent.
marker="# --- remote HPC helpers"

if [ -f "$HOME/.zshrc" ]; then
  cp -p "$HOME/.zshrc" "$HOME/.zshrc.bak.$(date +%Y%m%d)"
  python3 - "$HOME/.zshrc" "$here/zshrc_block.zsh" "$marker" <<'PY'
import re, sys
path, blockfile, marker = sys.argv[1], sys.argv[2], sys.argv[3]
block = open(blockfile).read().rstrip("\n") + "\n"
text = open(path).read()
pattern = re.escape(marker) + r".*?unset _hpc_cmd\n"
if marker in text:
    text = re.sub(pattern, block, text, flags=re.S)
else:
    text = text.rstrip("\n") + "\n\n" + block
open(path, "w").write(text)
PY
  echo "updated $HOME/.zshrc (backup: $HOME/.zshrc.bak.$(date +%Y%m%d))"
else
  echo "no ~/.zshrc found, skipped the zsh functions"
fi

echo
echo "done. try:  smtt    sls -l    sj logs"
