# Shared interactive Bash enhancements. This is a fragment, not a shell
# entrypoint: each platform keeps ownership of the entrypoint it requires.

case $- in
  *i*) ;;
  *) return ;;
esac

_workstation_paths() {
  local directory
  for directory in "$HOME/.local/bin" "$HOME/.cargo/bin" "$HOME/.bun/bin" "$HOME/.blood/bin"; do
    if [[ -d "$directory" && ":$PATH:" != *":$directory:"* ]]; then
      PATH="$directory:$PATH"
    fi
  done
  export PATH
}
_workstation_paths
unset -f _workstation_paths

if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then
  command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init bash)"
  command -v atuin >/dev/null 2>&1 && eval "$(atuin init bash)"
  command -v starship >/dev/null 2>&1 && eval "$(starship init bash)"
fi

# The optional toolchain publishes its interactive probes via ~/.local/bin.
# No compiler or utilities are needed to start a shell.
if [[ ${BLOOD_SHIM_OFF:-0} != 1 && -x "$HOME/.local/bin/blood-toolchain" ]]; then
  if _blood_shell=$("$HOME/.local/bin/blood-toolchain" --shell) &&
     [[ $_blood_shell == /* && -r "$_blood_shell/blood.sh" ]]; then
    source "$_blood_shell/blood.sh" "$_blood_shell"
  fi
  unset _blood_shell
fi
