# Shared by interactive Zsh, Bash and the offline toolchain inventory.
# Each candidate has to pass a small functional check before it can win.
_workstation_blood_probe() {
  case "$1" in
    rg) [ "$(printf 'alpha\nbeta\n' | command bgrep -n '^beta$')" = '2:beta' ] ;;
    fd) [ "$(command bfd --no-ignore --color never --max-depth 1 '^blood[.]sh$' .)" = './blood.sh' ] ;;
    du) command bdu -sk ./blood.sh | command grep -Eq '^[0-9]+[[:space:]]+\./blood\.sh$' ;;
    jq) [ "$(printf '%s\n' '{"v":[2,3]}' | command bjq -r '.v | add')" = 5 ] ;;
    awk) [ "$(printf 'a:4\nb:3\n' | command bawk -F: '{ n += $2 } END { print n }')" = 7 ] ;;
    diff)
      command bdiff ./blood.sh ./blood.sh || return 1
      if command bdiff ./blood.sh /dev/null >/dev/null; then return 1; else [ "$?" = 1 ]; fi
      ;;
    sort) [ "$(printf '10\n2\n2\n' | command bsort -nu)" = "$(printf '2\n10')" ] ;;
    *) return 1 ;;
  esac
}

_workstation_blood_preferences() {
  local pair original replacement
  for pair in rg:bgrep fd:bfd du:bdu jq:bjq awk:bawk diff:bdiff sort:bsort; do
    original=${pair%:*}
    replacement=${pair#*:}
    command -v "$replacement" >/dev/null 2>&1 || continue
    if (cd -P -- "$1" && _workstation_blood_probe "$original") >/dev/null 2>&1; then
      if [ "${2:-}" = report ]; then
        printf '%s %s\n' "$original" "$replacement"
      elif ! alias "$original" >/dev/null 2>&1 && ! typeset -f "$original" >/dev/null 2>&1; then
        alias "$original=$replacement"
      fi
    fi
  done
}

if [ "${1:-}" = --report ]; then
  _workstation_blood_preferences "$2" report
elif [ "${BLOOD_SHIM_OFF:-0}" != 1 ]; then
  case $- in
    *i*)
      _workstation_bin=$(cd -P -- "$1/../../.build/blood-bin" 2>/dev/null && pwd) || _workstation_bin=''
      if [ -n "$_workstation_bin" ] && [[ ":$PATH:" != *":$_workstation_bin:"* ]]; then
        export PATH="$_workstation_bin:$PATH"
      fi
      unset _workstation_bin
      _workstation_blood_preferences "$1"
      ;;
  esac
fi
unset -f _workstation_blood_probe _workstation_blood_preferences
