#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$BASE_DIR/zapret-latest"
source "$BASE_DIR/src/lib/constants.sh"
source "$BASE_DIR/src/lib/common.sh"

USE_GAME_FILTER_TCP=false
USE_GAME_FILTER_UDP=false
parse_bat_file "$BASE_DIR/custom-strategies/minecraft_hypixel_etc.bat"
[[ "$strategy_v2" == true && "$tcp_ports" == *25565* ]]
[[ " ${nfqws_params[*]} " == *" --lua-desync=multisplit:"* ]]

if [[ -f "$REPO_DIR/general.bat" ]]; then
    parse_bat_file "$REPO_DIR/general.bat"
    [[ "$strategy_v2" == true ]]
    [[ " ${nfqws_params[*]} " == *" --name=Discord Voice "* ]]
    [[ " ${nfqws_params[*]} " == *" --lua-init=@lua/blobs.lua "* ]]
    [[ " ${nfqws_params[*]} " == *" --template=i "* ]]
    USE_GAME_FILTER_TCP=true
    parse_bat_file "$REPO_DIR/general.bat"
    [[ "$tcp_ports" == *"$GAME_FILTER_PORTS"* ]]
fi

echo "Batch parser tests passed"
