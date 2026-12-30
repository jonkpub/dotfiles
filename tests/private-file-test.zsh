#!/bin/zsh
emulate -LR zsh
setopt errexit nounset pipefail
python3 -I "${0:A:h:h}/tests/private_files_test.py"
python3 -I -m unittest discover -s "${0:A:h:h}/environments" -p test_switchblade_native_env.py
