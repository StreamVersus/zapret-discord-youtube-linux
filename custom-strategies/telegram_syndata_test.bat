@echo off
rem Experimental SYN-stage test for the Telegram IP observed on this connection.
rem This only covers 149.154.167.99:443, not all Telegram servers or the app.
set "BIN=%~dp0bin\"
set "LUA=%~dp0lua\"
start "telegram syndata test" /min "%BIN%winws2.exe" --wf-tcp-out=443 --wf-udp-out=443 ^
--lua-init=@"%LUA%zapret-lib.lua" --lua-init=@"%LUA%zapret-antidpi.lua" ^
--filter-l3=ipv4 --filter-tcp=443 --ipset-ip=149.154.167.99 --payload=empty --lua-desync=syndata
