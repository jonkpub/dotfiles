# Shared by the host adapters. Resolve beside the invoking script, never via PATH.
typeset -r planner="${0:A:h:h}/.build/workstation"
if [[ ! -x "$planner" ]]; then
  print -u2 -- "Missing Blood planner. Run ${0:A:h}/build-core first."
  exit 1
fi

workstation_profile_name() {
  local desktop=no
  if command -v omarchy >/dev/null 2>&1 || [[ -d /usr/share/omarchy ]]; then
    desktop=yes
  fi
  "$planner" profile "$(uname -s)" "$desktop"
}

# Descriptor-relative private file operations share one implementation.
typeset -r private_files_script="${0:A:h:h}/lib/private_files.py"
private_files() {
  command -v python3 >/dev/null 2>&1 || {
    print -u2 -- 'Python 3 is required for safe workstation file operations.'
    return 1
  }
  python3 -I "$private_files_script" "$@"
}
