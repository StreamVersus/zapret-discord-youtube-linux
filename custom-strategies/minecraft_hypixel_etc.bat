@echo off
chcp 65001 > nul
:: 65001 - UTF-8

cd /d "%~dp0"
call service.bat status_zapret
call service.bat check_updates
call service.bat load_game_filter
echo:

set "BIN=%~dp0bin\"
set "LISTS=%~dp0lists\"
set "LUA=%~dp0lua\"
cd /d %BIN%


start "zapret: %~n0" /min "%BIN%winws2.exe" ^
--wf-tcp-out=80,443,2053,2083,2087,2096,8443,25565 ^
--wf-udp-out=443,19294-19344,50000-50100,25565 ^

--lua-init=@"%LUA%blobs.lua" --lua-init=@"%LUA%zapret-lib.lua" --lua-init=@"%LUA%zapret-antidpi.lua" ^

--filter-tcp=25565 --ipset-exclude="%LISTS%ipset-exclude.txt" --payload=all --out-range=-n5 --lua-desync=multisplit:pos=1:seqovl=582:seqovl_pattern=tls_4pda:payload=all --new ^
