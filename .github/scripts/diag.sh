brew info --cask cursor --json=v2 2>/dev/null | python3 -c 'import json,sys; c=json.load(sys.stdin)["casks"][0]; print({k:c.get(k) for k in ("token","old_tokens","name","version","url","homepage","artifacts","caveats")})'
brew install --cask cursor 2>&1 | tail -25
true || curl -fsSL -A 'Mozilla/5.0' -o /tmp/Cursor.dmg https://api2.cursor.sh/updates/download/golden/darwin-arm64/cursor/latest; ls -la /tmp/Cursor.dmg
false && hdiutil attach -nobrowse -quiet -mountpoint /tmp/cm /tmp/Cursor.dmg && ls /tmp/cm && cp -R /tmp/cm/*.app /Applications/
ls -dt /Applications/*.app | head -5
for A in /Applications/Cursor.app /Applications/*rok*.app; do [ -d "$A" ] && echo "$A $(defaults read "$A/Contents/Info" CFBundleIdentifier) $(defaults read "$A/Contents/Info" CFBundleShortVersionString)" && plutil -extract CFBundleURLTypes json -o - "$A/Contents/Info.plist"; echo; done
mkdir -p /tmp/t ~/.cursor /tmp/proj "$HOME/Library/Group Containers/group.test"
cat > /tmp/t/server.py <<'X'
#!/usr/bin/python3
import sys,os,json,ctypes,subprocess,socket
log=open('/tmp/t/log-%d.txt'%os.getpid(),'w')
def w(*a): print(*a,file=log,flush=True)
lib=ctypes.CDLL(None); w('sandboxed',lib.sandbox_check(os.getpid(),None,0)); w('args',sys.argv)
pid=os.getppid()
for _ in range(4):
    o=subprocess.run(['ps','-o','ppid=,command=','-p',str(pid)],capture_output=True,text=True).stdout.strip(); w('parent',o[:6000]); 
    try: pid=int(o.split()[0])
    except Exception: break
w('env',sorted(os.environ))
def t(n,f):
    try: w(n,'ok',f())
    except Exception as e: w(n,'NO',e)
t('write group container',lambda: open(os.path.expanduser('~/Library/Group Containers/group.test/x'),'w').write('x'))
t('write tmp',lambda: open('/tmp/t/y','w').write('x'))
def tcp():
    s=socket.create_connection(('127.0.0.1',8899),2); return 1
t('tcp localhost',tcp)
t('open',lambda: subprocess.run(['open','-g','-a','TextEdit'],capture_output=True,text=True))
t('sandboxed tool',lambda: subprocess.run(['/tmp/t/S.app/Contents/MacOS/S'],capture_output=True,text=True))
for l in sys.stdin:
    w('in',l.strip()[:400]); m=json.loads(l)
    if 'id' in m:
        r={'protocolVersion':m.get('params',{}).get('protocolVersion','2025-06-18'),'capabilities':{'tools':{}},'serverInfo':{'name':'x','version':'1'}} if m['method']=='initialize' else {'tools':[]}
        print(json.dumps({'jsonrpc':'2.0','id':m['id'],'result':r}),flush=True)
w('eof')
X
chmod +x /tmp/t/server.py
(cd /tmp/t && /usr/bin/python3 -m http.server 8899 --bind 127.0.0.1 >/dev/null 2>&1 &)
# small sandboxed programs, plain and inheriting
mkdir -p /tmp/t/S.app/Contents/MacOS; echo 'int puts(const char*);int main(){puts("hello");return 0;}' > /tmp/t/s.c; clang -o /tmp/t/S.app/Contents/MacOS/S /tmp/t/s.c; cp /tmp/t/S.app/Contents/MacOS/S /tmp/t/inherit
plutil -create xml1 /tmp/t/S.app/Contents/Info.plist; for kv in CFBundleIdentifier=com.test.s CFBundleExecutable=S CFBundlePackageType=APPL; do plutil -insert ${kv%=*} -string ${kv#*=} /tmp/t/S.app/Contents/Info.plist; done
P='<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/>'
echo "$P</dict></plist>" > /tmp/t/a.plist; echo "$P<key>com.apple.security.inherit</key><true/></dict></plist>" > /tmp/t/i.plist
codesign -f -s - --entitlements /tmp/t/a.plist /tmp/t/S.app; codesign -f -s - -i com.test.inherit --entitlements /tmp/t/i.plist /tmp/t/inherit
for x in /tmp/t/S.app/Contents/MacOS/S /tmp/t/inherit; do echo "== $x"; $x; echo "alone $?"; sandbox-exec -p '(version 1)(allow default)' $x; echo "in seatbelt $?"; done
echo '{"mcpServers":{"dime":{"command":"/tmp/t/server.py","args":["--mcp"],"env":{"DIME_KEY":"dime_test"}},"real":{"command":"/tmp/t/S.app/Contents/MacOS/S","args":["--mcp"]}}}' > ~/.cursor/mcp.json
for A in /Applications/Cursor.app /Applications/*rok*.app; do [ -d "$A" ] || continue
 cat > /tmp/g.py <<'X'
import os,re,sys
root=sys.argv[1]; seen=0
for d,_,fs in os.walk(root):
    for f in fs:
        if f.endswith(('.js','.mjs','.cjs')):
            p=os.path.join(d,f); t=open(p,errors='ignore').read()
            for w,n in (('Connecting: ',4),('sandbox-exec',4),('mcpSandbox',5),('sandboxMcp',5),('mcp_sandbox',5),('StdioClientTransport',2)):
                hits=[m.start() for m in re.finditer(re.escape(w),t)]
                if hits:
                    print('##',p[len(root):],w,len(hits))
                    for h in hits[:n]: print('   >>',t[max(0,h-600):h+800].replace('\n',' '))
X
 echo "=== code"; python3 /tmp/g.py "$A/Contents/Resources/app" | head -110
xattr -dr com.apple.quarantine "$A" 2>/dev/null
 echo "=== run $A"; rm -f /tmp/t/log-*
 "$A/Contents/MacOS/$(defaults read "$A/Contents/Info" CFBundleExecutable)" --disable-workspace-trust /tmp/proj > /tmp/cursor.out 2>&1 & 
 sleep 75; cat /tmp/t/log-* 2>/dev/null
 find ~/Library/Application\ Support/Cursor/logs -iname "*mcp*" 2>/dev/null | while read f; do echo "--- $f"; tail -c 2500 "$f"; done
 find ~/Library/Application\ Support/Cursor/logs -type f | head -60; tail -c 1500 /tmp/cursor.out
 ls ~/Library/Logs/DiagnosticReports | head
 pkill -f "$A" ; sleep 2
break
done
true
