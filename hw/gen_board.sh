#!/bin/bash
# WSL helper for hw/build_quartus.ps1: generate the Quartus project (hw/soc.py --board).
# Raw LiteX output stays on WSL ext4 (~/build/de10lite_doom/litex_board); the self-contained
# Windows-readable project is exported to build/l4/gateware by soc.py.
source "$HOME/tools/litex-venv/bin/activate"
export PATH="$HOME/.local/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1
python hw/soc.py --board --output-dir "$HOME/build/de10lite_doom/litex_board" "$@"
