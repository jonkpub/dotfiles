# Shared by the plugin builder and launcher installer. Only accept stable tags.
switchblade_metadata() {
  if (( $+commands[gh] )) && gh auth status --hostname github.com >/dev/null 2>&1; then
    gh api --hostname github.com "repos/$1/releases/$2"
  else
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "https://api.github.com/repos/$1/releases/$2"
  fi
}

switchblade_latest() {
  switchblade_metadata anomalyco/switchblade latest > "$1" || return 1
  [[ -s "$1" ]] || return 1
  perl -MJSON::PP -0777 -ne '
    my $r = decode_json($_);
    die "Unexpected Switchblade release\n" if $r->{draft} || $r->{prerelease} || $r->{tag_name} !~ /^v\d+\.\d+\.\d+\z/;
    print $r->{tag_name};
  ' "$1"
}

switchblade_sha256() {
  # Arch ships Digest::SHA with Perl but packages the shasum CLI separately.
  perl -MDigest::SHA -e 'print Digest::SHA->new(256)->addfile(\*STDIN)->hexdigest' < "$1"
}

# Operate only on the disposable SDK checkout. Recent releases moved the
# generator from a shell heredoc to Blood. Refuse an unfamiliar writer.
switchblade_arm_target() {
  local writer="$1/scripts/write-build-info.sh" fixture="$1/src/updater/updater_tests.blood"
  [[ -f "$writer" && ! -L "$writer" && -f "$fixture" && ! -L "$fixture" ]] || return 1
  if grep -Fq 'tools/write_build_info.blood' "$writer"; then
    writer="$1/tools/write_build_info.blood"
  fi
  [[ -f "$writer" && ! -L "$writer" ]] || return 1
  [[ $(grep -c 'SWITCHBLADE_LINUX_TARGET.*linux-x64' "$writer") == 1 ]] || return 1
  grep -q 'linux-x64' "$fixture" || return 1
  perl -pi -e 's/linux-x64/linux-arm64/g if /SWITCHBLADE_LINUX_TARGET/' "$writer" || return 1
  perl -pi -e 's/linux-x64/linux-arm64/g' "$fixture" || return 1
  grep -q 'SWITCHBLADE_LINUX_TARGET.*linux-arm64' "$writer" && ! grep -q 'linux-x64' "$fixture"
}

switchblade_download() {
  local repo="$1" tag="$2" asset="$3" metadata="$4" out="$5" digest
  [[ -s "$metadata" ]] || return 1
  digest="$(ASSET="$asset" TAG="$tag" perl -MJSON::PP -0777 -ne '
    my $r = decode_json($_);
    die "Release mismatch\n" unless $r->{tag_name} eq $ENV{TAG};
    my @a = grep { $_->{name} eq $ENV{ASSET} } @{$r->{assets}};
    die "Missing verified asset $ENV{ASSET}\n" unless @a == 1 && $a[0]{digest} =~ /^sha256:([0-9a-f]{64})\z/;
    print $1;
  ' "$metadata")" || return 1
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "https://github.com/$repo/releases/download/$tag/$asset" -o "$out" || return 1
  [[ "$(switchblade_sha256 "$out")" == "$digest" ]] || { print -u2 "Checksum mismatch for $asset"; return 1; }
}
