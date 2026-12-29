#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
umask 077
exec python3 -I "${0:A:h}/search-quality.py"
