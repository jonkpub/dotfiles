# Sourced inside a private disposable HOME. Keep the checkout under test
# independent of any user installation, build receipts or paired artifacts.
launcher_fixture() {
  local repo=$1 fixture=$HOME/dotfiles
  export SWITCHBLADE_HOME=$HOME/s
  unset SWITCHBLADE_CONTROL_SOCK
  local pack=$SWITCHBLADE_HOME/config/extensions/dotfiles
  local state=$HOME/.local/share/workstation/service
  [[ $HOME == ${HOME:A} && ! -e $fixture && ! -e $state && ! -e $SWITCHBLADE_HOME ]] || return 1
  mkdir -p "$fixture"/{bin,lib,.build,integrations/switchblade} "$pack"
  cp "$repo"/bin/{dev-stack,workspace,workspace-switchblade,workspace-pair,workspace-reveal} "$fixture/bin/"
  cp "$repo"/lib/{workspace-launcher.py,workspace_pair.py,workspace-key.zsh} "$fixture/lib/"
  cp "$repo/tests/fixtures/launcher.py" "$HOME/switchblade"
  chmod 700 "$HOME/switchblade"
  local ws=${WS:-$repo/.build/workstation}
  if [[ -x "$ws" ]]; then ln -s "$ws" "$fixture/.build/workstation"; fi
  print 'fixture' > "$pack/switchblade.toml"
  cp "$pack/switchblade.toml" "$fixture/integrations/switchblade/"
  printf '\0asm%s' ${(r:64::~:)${:-DOTFILES_LOCAL_KEY_V1}} > "$fixture/.build/switchblade-template.wasm"
  "$fixture/bin/workspace-pair" "$pack"
  local compiled=$(shasum -a 256 "$fixture/.build/switchblade-template.wasm" | cut -d ' ' -f 1)
  print "v1.2.3 ${(l:40::a:)${:-a}} $compiled" > "$fixture/.build/switchblade-sdk"
  print "$compiled $(shasum -a 256 "$pack/switchblade.toml" | cut -d ' ' -f 1)" > "$state/plugin.sha256"
}
