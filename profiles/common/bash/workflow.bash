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

# install-core links this fragment by absolute path, including on Omarchy.
_workstation_fragment=${BASH_SOURCE[0]}
if [[ -L "$_workstation_fragment" ]]; then
  _workstation_fragment=$(readlink "$_workstation_fragment")
fi
_workstation_common=${_workstation_fragment%/*}/..
if [[ -r "$_workstation_common/blood.sh" ]]; then
  source "$_workstation_common/blood.sh" "$_workstation_common"
fi
unset _workstation_fragment _workstation_common
