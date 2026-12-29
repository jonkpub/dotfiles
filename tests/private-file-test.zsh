#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
python3 -I "${0:A:h:h}/tests/private_files_test.py"
