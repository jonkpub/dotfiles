# Called by local clients and the service launcher. Keep the credential out of
# argv and the environment. Check the open file before reading any bytes.
workspace_key() {
  emulate -L zsh
  setopt nounset
  local file=$1 fd LC_ALL=C
  local -A st
  # A caller may have exported a variable of the same name.
  unset secret
  if [[ $OSTYPE == darwin* ]]; then
    # POSIX 0600 does not rule out a named-user allow ACL. Read only after
    # checking the actual descriptor and parent ACL via the private helper.
    local helper=${${(%):-%x}:A:h}/workspace-private-key.py
    secret=$(python3 -I "$helper" --read "$file") || return 1
    [[ $secret =~ '^[0-9a-f]{64}$' ]] || return 1
    return 0
  fi
  [[ ${file:A} == $file && -d $file:h && -O $file:h && -f $file && ! -L $file ]] || return 1
  zmodload zsh/stat && zmodload zsh/system || return 1
  zstat -H st "$file:h" && (( (st[mode] & 63) == 0 )) || return 1
  sysopen -r -o cloexec,nofollow,nonblock -u fd "$file" || return 1
  {
    zstat -H st -f "$fd" && (( (st[mode] & 61440) == 32768 && (st[mode] & 63) == 0 &&
      st[uid] == EUID && st[nlink] == 1 && st[size] == 64 )) || return 1
    sysread -i "$fd" -s 64 secret && [[ $secret =~ '^[0-9a-f]{64}$' ]] || return 1
  } always {
    exec {fd}<&-
  }
}
