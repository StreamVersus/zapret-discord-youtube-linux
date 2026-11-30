@echo off
rem YouTube experiments based on https://github.com/bol-van/zapret2/discussions/172
rem Test individually. TCP profile affects all port 443 traffic so wssize can see SYN packets.
set "BIN=%~dp0bin\"
set "LISTS=%~dp0lists\"
set "LUA=%~dp0lua\"
start "zapret" /min "%BIN%winws2.exe" --wf-tcp-out=443 --wf-udp-out=443 ^
--ipcache-hostname=1 --lua-init=@"%LUA%blobs.lua" --lua-init=@"%LUA%zapret-lib.lua" --lua-init=@"%LUA%zapret-antidpi.lua" ^
--filter-tcp=443 --out-range=-d10 --lua-desync=wssize:wsize=1:scale=6 --payload=tls_client_hello --lua-desync=multidisorder:pos=1,sniext+1,host+1,midsld-2,midsld,midsld+2,endhost-1 --new ^
--filter-udp=443 --hostlist="%LISTS%list-google.txt" --payload=quic_initial --lua-desync=fake:blob=quic_google:repeats=2
