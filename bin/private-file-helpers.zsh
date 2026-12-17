# Helpers for creating private files without reopening a temporary pathname.
# Callers must run under zsh and keep PRIVATE_TEMP_FD open until publication.

typeset -g PRIVATE_TEMP_PATH=""
typeset -gi PRIVATE_TEMP_FD=-1

private_directory_is_safe() {
  local directory="$1" mode

  [[ -d "$directory" && ! -L "$directory" && -O "$directory" ]] || return 1
  if mode="$(stat -f '%Lp' "$directory" 2>/dev/null)"; then
    :
  elif mode="$(stat -c '%a' -- "$directory" 2>/dev/null)"; then
    :
  else
    return 1
  fi

  [[ "$mode" == <-> ]] || return 1
  (( ${#mode} >= 3 )) || return 1
  [[ "${mode[-2]}" != [2367] && "${mode[-1]}" != [2367] ]]
}

open_private_temp_file() {
  local directory="$1" stem="$2" candidate
  local -i attempt

  PRIVATE_TEMP_PATH=""
  PRIVATE_TEMP_FD=-1
  zmodload zsh/system 2>/dev/null || return 1

  for (( attempt = 1; attempt <= 128; attempt++ )); do
    candidate="$directory/.$stem.$$.${RANDOM}.${RANDOM}.$attempt"
    if sysopen -w -m 0600 -o creat,excl,nofollow,cloexec -u PRIVATE_TEMP_FD "$candidate" 2>/dev/null; then
      PRIVATE_TEMP_PATH="$candidate"
      return 0
    fi
  done

  return 1
}

private_temp_matches_descriptor() {
  local descriptor_path
  (( PRIVATE_TEMP_FD >= 0 )) || return 1
  [[ -n "$PRIVATE_TEMP_PATH" ]] || return 1
  descriptor_path="/dev/fd/$PRIVATE_TEMP_FD"
  [[ -f "$PRIVATE_TEMP_PATH" && ! -L "$PRIVATE_TEMP_PATH" && -e "$descriptor_path" && "$PRIVATE_TEMP_PATH" -ef "$descriptor_path" ]]
}

close_private_temp_file() {
  if (( PRIVATE_TEMP_FD >= 0 )); then
    exec {PRIVATE_TEMP_FD}>&-
    PRIVATE_TEMP_FD=-1
  fi
}

discard_private_temp_file() {
  if private_temp_matches_descriptor; then
    rm -f -- "$PRIVATE_TEMP_PATH"
  fi
  close_private_temp_file
  PRIVATE_TEMP_PATH=""
}
