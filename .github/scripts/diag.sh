set -x
APP=$(find build/Build/Products -maxdepth 2 -name Dime.app | head -1); APP=$(realpath "$APP")
cat > /tmp/e.plist <<X
<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.application-groups</key><array><string>group.com.rafaelsoh.dime</string></array><key>com.apple.security.network.client</key><true/><key>com.apple.security.files.user-selected.read-write</key><true/></dict></plist>
X
codesign --force --timestamp=none -s - --deep "$APP"; codesign --force --timestamp=none -s - --entitlements /tmp/e.plist "$APP"
sudo cp -R "$APP" /Applications/Dime.app; B=/Applications/Dime.app/Contents/MacOS/Dime
crash() { sleep 4; for f in ~/Library/Logs/DiagnosticReports/Dime*.ips; do [ -f "$f" ] && grep -hE '"(exception|termination|asi|parentProc)"' "$f"; done; rm -f ~/Library/Logs/DiagnosticReports/Dime*; }
echo "=== direct"; echo '{"jsonrpc":"2.0","id":1,"method":"ping"}' | $B --mcp; echo "exit $?"; crash
echo "=== no argument"; ( $B < /dev/null & p=$!; sleep 5; kill -0 $p && echo "still running"; kill $p; wait $p; echo "exit $?" ); crash
echo "=== seatbelt"; echo '{"jsonrpc":"2.0","id":1,"method":"ping"}' | sandbox-exec -p '(version 1)(allow default)' $B --mcp; echo "exit $?"; crash
echo "=== node, as an MCP client"
cat > /tmp/c.js <<'X'
const {spawn}=require('child_process');const p=spawn(process.argv[2],['--mcp'],{stdio:['pipe','pipe','pipe']});
p.stdout.on('data',d=>console.log('out',String(d).slice(0,400)));p.stderr.on('data',d=>console.log('err',String(d)));p.on('exit',(c,s)=>console.log('exit',c,s));
const s=m=>p.stdin.write(JSON.stringify({jsonrpc:'2.0',...m})+'\n');
s({id:0,method:'server/discover',params:{}});s({id:1,method:'initialize',params:{protocolVersion:'2025-11-25',capabilities:{},clientInfo:{name:'x',version:'1'}}});s({method:'notifications/initialized'});s({id:2,method:'tools/list'});
setTimeout(()=>{console.log('alive',p.exitCode===null);p.stdin.end()},4000);
X
node /tmp/c.js $B; crash
echo "=== cursor"; brew install --cask cursor 2>&1 | tail -3
C=/Applications/Cursor.app; defaults read $C/Contents/Info CFBundleShortVersionString
mkdir -p ~/.cursor; echo '{"mcpServers":{"dime":{"command":"'$B'","args":["--mcp"],"env":{"DIME_KEY":"dime_test"}}}}' > ~/.cursor/mcp.json
mkdir -p /tmp/proj; open -a Cursor /tmp/proj; for i in 1 2 3 4 5 6 7 8; do sleep 10; pgrep -fl "Dime --mcp"; done
find ~/Library/Application\ Support/Cursor/logs -iname "*mcp*" | while read f; do echo "--- $f"; tail -c 3000 "$f"; done; crash
screencapture -x /tmp/diag.png || true
echo "=== how Cursor starts servers"
cat > /tmp/g.py <<'X'
import os,re
root='/Applications/Cursor.app/Contents/Resources/app'
for d,_,fs in os.walk(root):
    for f in fs:
        if f.endswith(('.js','.mjs','.cjs')):
            p=os.path.join(d,f); t=open(p,errors='ignore').read()
            for w in ('StdioClientTransport','Connecting: ','sandbox-exec','server/discover'):
                hits=[m.start() for m in re.finditer(re.escape(w),t)]
                if hits:
                    print('##',p[len(root):],w,len(hits))
                    for h in hits[:3]: print('   >>',t[max(0,h-500):h+900].replace('\n',' '))
X
python3 /tmp/g.py | cut -c1-1600 | head -150
true
