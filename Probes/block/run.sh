WHICH=safari,killed,chrome,edge,new,403
ls -lde /Library /Library/Application\ Support /Library/PrivilegedHelperTools /Library/LaunchDaemons /etc/hosts; sw_vers; sysctl -n machdep.cpu.brand_string
for a in "Google Chrome" "Microsoft Edge" Firefox Safari; do echo "$a $(defaults read "/Applications/$a.app/Contents/Info" CFBundleShortVersionString)"; done
python3 -m venv /tmp/v && /tmp/v/bin/pip -q install selenium 2>&1 | grep -v notice
sudo safaridriver --enable; mkdir -p /tmp/py
cat > /tmp/py/lib.py <<'LIB'
# Drives the real browsers of the machine.
import json, os, subprocess, sys, tempfile, time, threading
from selenium import webdriver
from selenium.webdriver.common.by import By

DOH = "https://cloudflare-dns.com/dns-query"
SITES = ["https://www.youtube.com/?b=%d", "https://youtube.com/?b=%d", "https://m.youtube.com/?b=%d", "https://music.youtube.com/?b=%d",
         "https://youtu.be/jNQXAC9IVRw?b=%d", "https://www.youtube-nocookie.com/embed/jNQXAC9IVRw?b=%d", "https://studio.youtube.com/?b=%d",
         "https://consent.youtube.com/?b=%d", "https://www.youtubekids.com/?b=%d", "https://i.ytimg.com/vi/jNQXAC9IVRw/default.jpg?b=%d"]
OTHER = ["https://example.com/?b=%d", "https://www.google.com/?b=%d"]

def start(name, folder=None):
    kind, _, mode = name.partition("+")
    if kind in ("chrome", "edge"):
        o = webdriver.ChromeOptions() if kind == "chrome" else webdriver.EdgeOptions()
        folder = folder or tempfile.mkdtemp()
        o.add_argument("--user-data-dir=" + folder)
        o.add_argument("--no-first-run"); o.add_argument("--lang=en-US")
        o.add_experimental_option("excludeSwitches", ["enable-automation", "disable-background-networking"])
        if mode == "doh": o.add_experimental_option("localState", {"dns_over_https.mode": "secure", "dns_over_https.templates": DOH})
        if mode == "off": o.add_experimental_option("localState", {"dns_over_https.mode": "off"})
        o.page_load_strategy = "eager"
        d = webdriver.Chrome(options=o) if kind == "chrome" else webdriver.Edge(options=o)
    elif kind == "firefox":
        o = webdriver.FirefoxOptions()
        o.set_preference("intl.accept_languages", "en-US")
        # geckodriver turns the system proxy off by default; people have 5.
        o.set_preference("network.proxy.type", 5)
        if mode == "doh":
            o.set_preference("network.trr.mode", 3); o.set_preference("network.trr.uri", DOH)
        o.page_load_strategy = "eager"
        d = webdriver.Firefox(options=o)
    else:
        o = webdriver.SafariOptions()
        o.page_load_strategy = "eager"
        for i in range(6):
            try: d = webdriver.Safari(options=o); break
            except Exception as e: last = e; sh("pkill -x safaridriver"); time.sleep(3)
        else: raise last
    try: d.command_executor.client_config.timeout = 45
    except Exception: pass
    d.set_page_load_timeout(25); d.set_script_timeout(15)
    return d

def visit(d, url):
    if "%d" in url: url = url % int(time.time() * 1000)
    t = time.time()
    try:
        d.get(url); error = ""
    except Exception as e:
        error = str(e).split("\n")[0].replace("Message: ", "")[:110]
    try:
        info = d.execute_script("return [location.href, document.title, document.body ? document.body.innerText.slice(0, 80) : '']")
    except Exception as e:
        info = ["?", str(e).split("\n")[0][:60], ""]
    took = time.time() - t
    href, title, body = info
    bad = error or href.startswith(("chrome-error", "about:", "safari-resource", "?")) or "Failed to open" in title or "can’t" in title.lower() or "Problem loading" in title
    return dict(open=not bad, url=url, href=href[:70], title=title[:50], body=" ".join(body.split())[:60], error=error, took=round(took, 1))

def fetch(d, path="/robots.txt"):
    try:
        return d.execute_async_script("""const done = arguments[arguments.length-1];
          fetch(arguments[0] + '?b=' + Date.now(), {cache:'no-store'}).then(r => done('HTTP ' + r.status), e => done('ERR ' + e.message))""", path)
    except Exception as e: return "ERR " + str(e).split("\n")[0][:80]

def proto(d):
    try: return d.execute_script("return performance.getEntriesByType('navigation')[0].nextHopProtocol")
    except Exception: return "?"

def show(tag, r): print("  %-26s %-6s %-46s %4.1fs %s | %s %s" % (tag, "OPEN" if r["open"] else "closed", r["url"].split("?b=")[0][:46], r["took"], r["href"], r["title"], r["error"]), flush=True)

def sh(c, **k): 
    r = subprocess.run(c, shell=True, capture_output=True, text=True, **k); return (r.stdout + r.stderr).strip()

def shot(name): os.makedirs("out/pictures", exist_ok=True); sh("screencapture -x out/pictures/%s.png" % name)
def quit(d):
    name = d.capabilities.get("browserName", "").lower() if hasattr(d, "capabilities") else ""
    try: d.quit()
    except Exception: pass
    time.sleep(1); sh({"chrome": "pkill -9 -f 'Google Chrome'", "msedge": "pkill -9 -f 'Microsoft Edge'", "microsoftedge": "pkill -9 -f 'Microsoft Edge'", "firefox": "pkill -9 -x firefox", "safari": "pkill -9 -x Safari"}.get(name, "true"))
def body(d, n=260):
    try: return " ".join(d.execute_script("return document.body.innerText.slice(0,%d)" % n).split())
    except Exception as e: return "?" + str(e)[:80]

LIB
cat > /tmp/py/tool.swift <<'TOOL'
import Foundation
import SystemConfiguration
import CFNetwork
// tool set UUID JSON | tool get UUID | tool proxies | tool url URL... | tool pac FILE URL... | tool pacurl PACURL URL... | tool for URL...
let a = CommandLine.arguments
func brief(_ list: CFArray?) -> String { ((list as? [[String: Any]]) ?? []).map { d in d.filter { !$0.key.contains("JavaScript") }.map { "\($0.key.replacingOccurrences(of: "kCFProxy", with: "")):\($0.value)" }.sorted().joined(separator: ",") }.joined(separator: " | ") }
switch a[1] {
case "set", "get":
    let p = SCPreferencesCreate(nil, "probe" as CFString, nil)!
    let path = "/NetworkServices/\(a[2])/Proxies" as CFString
    if a[1] == "get" { print((SCPreferencesPathGetValue(p, path) as NSDictionary?) ?? [:]); break }
    let o = try! JSONSerialization.jsonObject(with: Data(a[3].utf8)) as! NSDictionary
    print("set", SCPreferencesPathSetValue(p, path, o), SCPreferencesCommitChanges(p), SCPreferencesApplyChanges(p))
case "proxies": print(CFNetworkCopySystemProxySettings()!.takeRetainedValue())
case "for":
    let s = CFNetworkCopySystemProxySettings()!.takeRetainedValue()
    for u in a.dropFirst(2) { print("  for", u, "->", brief(CFNetworkCopyProxiesForURL(URL(string: u)! as CFURL, s).takeRetainedValue())) }
case "pac":
    let js = try! String(contentsOfFile: a[2], encoding: .utf8)
    for u in a.dropFirst(3) {
        var e: Unmanaged<CFError>?
        let r = CFNetworkCopyProxiesForAutoConfigurationScript(js as CFString, URL(string: u)! as CFURL, &e)?.takeRetainedValue()
        print("  script", u, "->", brief(r), e.map { "\($0.takeRetainedValue())" } ?? "")
    }
case "url":
    for u in a.dropFirst(2) {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 8
        let s = DispatchSemaphore(value: 0); let t = Date()
        URLSession(configuration: c).dataTask(with: URL(string: u)!) { _, r, e in
            let e = e as NSError?
            print("  URLSession", u, (r as? HTTPURLResponse)?.statusCode ?? 0, e.map { "\($0.domain) \($0.code) under \(($0.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0)" } ?? "", String(format: "%.1fs", Date().timeIntervalSince(t))); s.signal()
        }.resume(); s.wait()
    }
default: break
}

TOOL
cat > /tmp/py/srv.py <<'SRV'
# A small server that gives the PAC and answers as a proxy in the way written in /tmp/py/mode. It writes down who asks.
import socket, threading, time, sys
PAC = open("/tmp/py/served.pac").read
def handle(c, a):
    try:
        c.settimeout(5); data = b""
        while b"\r\n\r\n" not in data and len(data) < 8000:
            p = c.recv(4096)
            if not p: break
            data += p
        text = "".join(x if 31 < ord(x) < 127 or x in "\r\n" else "." for x in data.decode("latin1")); line = text.split("\r\n")[0]
        agent = [l for l in text.split("\r\n") if l.lower().startswith("user-agent")]
        mode = open("/tmp/py/mode").read().strip()
        with open("/tmp/py/srv.log", "a") as f: f.write("%s [%s] %s | %s\n" % (time.strftime("%H:%M:%S"), mode, line[:70], (agent or ["-"])[0][:80]))
        if line.startswith("GET /pac"):
            b = PAC().encode(); c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/x-ns-proxy-autoconfig\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(b) + b)
        elif mode in ("403", "502", "404", "407", "451"):
            c.sendall(("HTTP/1.1 %s Blocked\r\nContent-Type: text/html\r\nContent-Length: 7\r\nConnection: close\r\n\r\nBlocked" % mode).encode())
        elif mode == "200close": c.sendall(b"HTTP/1.1 200 OK\r\n\r\n")
        elif mode == "200junk": c.sendall(b"HTTP/1.1 200 OK\r\n\r\n"); time.sleep(.2); c.sendall(b"HTTP/1.1 400 Bad\r\n\r\n"); 
        elif mode == "200alert": c.sendall(b"HTTP/1.1 200 OK\r\n\r\n"); c.recv(4096); c.sendall(bytes([21, 3, 3, 0, 2, 2, 49])); time.sleep(.2)
        elif mode == "hang": time.sleep(30)
    except Exception as e: pass
    finally: c.close()
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", 47200)); s.listen(64)
while True:
    c, a = s.accept(); threading.Thread(target=handle, args=(c, a), daemon=True).start()

SRV
swiftc -O /tmp/py/tool.swift -o /tmp/py/tool 2>&1 | grep error
echo 'function FindProxyForURL(url, host) { return "DIRECT"; }' > /tmp/py/served.pac; echo 403 > /tmp/py/mode; : > /tmp/py/srv.log
python3 /tmp/py/srv.py & 
plutil -convert json -o - /Library/Preferences/SystemConfiguration/preferences.plist | python3 -c "
import json,sys
for k,v in json.load(sys.stdin)['NetworkServices'].items(): print(k, v.get('UserDefinedName'), v.get('Interface'), 'Proxies:', v.get('Proxies'), 'inactive', v.get('__INACTIVE__'))"
ID=$(plutil -convert json -o - /Library/Preferences/SystemConfiguration/preferences.plist | python3 -c "import json,sys;print(list(json.load(sys.stdin)['NetworkServices'])[0])"); echo "service $ID"
cat > /tmp/py/e.py <<'A'
from lib import *
import base64, re
ID = sys.argv[1]
def put(d): return sh("sudo /tmp/py/tool set %s '%s'" % (ID, json.dumps(d)))
import plistlib
base = plistlib.load(open("/Library/Preferences/SystemConfiguration/preferences.plist", "rb"))["NetworkServices"][ID].get("Proxies", {})
print("base", base)
names = "youtube.com youtu.be youtube-nocookie.com youtubekids.com ytimg.com googlevideo.com"
def js(port): return 'function FindProxyForURL(url, host) { host = host.toLowerCase(); var b = %s; for (var i = 0; i < b.length; i++) if (host == b[i] || dnsDomainIs(host, "." + b[i])) return "PROXY 127.0.0.1:%d"; return "DIRECT"; }' % (json.dumps(names.split()), port)
def data(port): return "data:application/x-ns-proxy-autoconfig;base64," + base64.b64encode(js(port).encode()).decode()
def supplemental(port): 
    keys = "".join("d.add %sEnable # 1\nd.add %sProxy 127.0.0.1\nd.add %sPort # %d\n" % (k, k, k, port) for k in ("HTTP", "HTTPS"))
    print(sh("sudo scutil <<E\nd.init\nd.add SupplementalMatchDomains * %s\n%sset State:/Network/Service/org.brisa.probe/Proxies\nquit\nE" % (names, keys)))
def off(): sh("printf 'remove State:/Network/Service/org.brisa.probe/Proxies\nquit\n' | sudo scutil")
Y, S, E = "https://www.youtube.com/", "https://studio.youtube.com/", "https://example.com/"
print("==== PAC alone in CFNetwork"); put({**base, "ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": data(9)}); time.sleep(2)
print(sh("/tmp/py/tool for %s; /tmp/py/tool url %s %s %s" % (Y, Y, S, E)))
print("==== supplemental alone"); put(base); supplemental(9); time.sleep(2)
print(sh("/tmp/py/tool for %s; /tmp/py/tool url %s %s %s" % (Y, Y, S, E)))
print("==== both"); put({**base, "ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": data(9)}); time.sleep(2)
print(sh("/tmp/py/tool for %s; /tmp/py/tool url %s %s %s" % (Y, Y, S, E)))
put(base); off(); time.sleep(2)
print(sh("/tmp/py/tool url %s" % Y))
def layers(on, port=9):
    if on: put({**base, "ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": data(port)}); supplemental(port)
    else: put(base); off()
    time.sleep(3)
def flows():
    out = []
    for l in sh("sudo nettop -L 1 -n -x -J state 2>/dev/null").split("\n"):
        m = re.search(r"(tcp|udp)([46]) ([0-9a-fA-F.:%a-z]+?)[:.](\d+)<->([0-9a-fA-F.:]+?)[:.](443)\b", l)
        if m: out.append((m[1], m[4], m[5], m[6]))
    return out
def cut(rows):
    open("/tmp/py/cut", "w").write("".join("block return quick proto %s from any port %s to %s port %s\n" % r for r in rows))
    print("   rules", len(rows), sh("sudo pfctl -q -E -a com.apple/org.brisa.cut -f /tmp/py/cut; sudo pfctl -q -a com.apple/org.brisa.cut -sr 2>/dev/null | head -4"))
def heal(): sh("sudo pfctl -q -a com.apple/org.brisa.cut -F rules; sudo pfctl -q -a com.apple/org.brisa.cut -F states")
which = sys.argv[2].split(",")
def guarded(name, f):
    print("==== " + name, flush=True); t = time.time()
    try: f()
    except Exception as e: print("FAILED", name, str(e)[:300])
    finally: heal(); layers(False); print("     (%d s)" % (time.time() - t), flush=True)
def exact():
    keep = sh("plutil -p /Library/Preferences/SystemConfiguration/preferences.plist")
    big = "data:application/x-ns-proxy-autoconfig;base64," + "Q" * 60000
    print(sh("sudo networksetup -setautoproxyurl Ethernet '%s'; sudo /tmp/py/tool get %s | wc -c; sudo /tmp/py/tool get %s | cut -c1-90" % (big, ID, ID)))
    print(sh("""printf 'get /NetworkServices/%s/Proxies\nd.remove ProxyAutoConfigEnable\nd.remove ProxyAutoConfigURLString\nset /NetworkServices/%s/Proxies\ncommit\napply\nquit\n' | sudo scutil --prefs""" % (ID, ID)))
    after = sh("plutil -p /Library/Preferences/SystemConfiguration/preferences.plist"); print("   exact", keep == after)
    print(sh("printf 'get /NetworkServices/none/Proxies\nd.show\nget /NetworkServices/%s\nd.show\nquit\n' | scutil --prefs" % ID))
    print(sh("sudo pfctl -s References; sudo pfctl -E; sudo pfctl -s References; sudo pfctl -s info | head -2; ls -la /private/var/select/sh; sysctl kern.bootsessionuuid kern.boottime; ls ~/Library/Preferences/com.apple.networkserviceproxy.plist && plutil -p ~/Library/Preferences/com.apple.networkserviceproxy.plist | cut -c1-200 | head -30; ls /Library/Preferences/*networkservice* /Library/Preferences/com.apple.networkextension*"))
def long():
    # Does scutil cut a long line?
    for n in (1500, 5000, 20000):
        v = "data:x," + "a" * n
        print(sh("""printf 'get /NetworkServices/%s/Proxies\nd.add ProxyAutoConfigURLString %s\nset /NetworkServices/%s/Proxies\ncommit\napply\nquit\n' | sudo scutil --prefs; sudo /tmp/py/tool get %s | wc -c""" % (ID, v, ID, ID)))
    put(base)
    layers(True); print(sh("/tmp/py/tool url https://www.youtube.com./ https://YOUTUBE.com/ https://notyoutube.com/")); print(sh("scutil --prefs <<< $'get /NetworkServices/%s/Proxies\nd.show\nquit'; networksetup -getautoproxyurl Ethernet" % ID))
def safari():
    s = start("safari"); r = visit(s, SITES[0]); print("   before", r["open"], proto(s), fetch(s)); time.sleep(4)
    print("   nettop", len(flows()), flows()[:12]); print("   lsof", sh("sudo lsof -nP -iTCP -sTCP:ESTABLISHED | grep -i webkit | awk '{print $1,$2,$9}' | head; ps -axo pid,ppid,user,comm | grep 'WebKit.Networking' | grep -v grep | cut -c1-60"))
    layers(True)
    for i in range(2): print("   layers", fetch(s), flush=True); time.sleep(2)
    cut(flows()); time.sleep(1)
    for i in range(3): print("   after the cut", fetch(s), flush=True); time.sleep(2)
    show("other site", visit(s, OTHER[0])); show("cut safari", visit(s, SITES[0])); time.sleep(3); shot("f-safari-cached"); print("       ", body(s))
    show("cut safari", visit(s, SITES[3])); time.sleep(1); shot("f-safari-error"); print("       ", body(s)); quit(s)
def killed():
    s = start("safari"); visit(s, SITES[0]); print("   ", fetch(s)); layers(True); print("   ", fetch(s))
    print(sh("pgrep -fl com.apple.WebKit.Networking | cut -c1-40; pkill -f com.apple.WebKit.Networking; sleep 1; pgrep -fl com.apple.WebKit.Networking | cut -c1-40"))
    for i in range(3): print("   after", fetch(s), s.current_url[:50]); time.sleep(1)
    show("killed safari", visit(s, OTHER[0])); show("killed safari", visit(s, SITES[0])); time.sleep(2); print("       ", body(s)); shot("f-killed-safari"); quit(s)
def chromium(n):
    def f():
        x = start(n); r = visit(x, SITES[0]); print("   before", r["open"], proto(x), fetch(x)); time.sleep(5); layers(True)
        for i in range(2): print("   layers", fetch(x), flush=True); time.sleep(2)
        show("open " + n, visit(x, SITES[0])); time.sleep(4); shot("f-cached-" + n); print("       ", body(x))
        show("open " + n, visit(x, SITES[3])); time.sleep(1); shot("f-error-" + n); print("       ", body(x))
        show("open " + n, visit(x, OTHER[0])); quit(x)
    return f
def fresh(n, port=9):
    def f():
        layers(True, port); x = start(n)
        for u in (SITES[0], SITES[6], SITES[9], OTHER[0]): show("new " + n, visit(x, u)); 
        visit(x, SITES[0]); time.sleep(1); shot("f-new-%s-%d" % (n, port)); print("       ", body(x)); quit(x)
    return f
guarded("exact", exact)
if "long" in which: guarded("long lines and odd hosts", long)
sh("open -a Safari; sleep 8; osascript -e 'quit app \"Safari\"'")
if "safari" in which: guarded("safari open", safari)
if "killed" in which: guarded("safari network process", killed)
for n in ("firefox", "chrome", "edge"):
    if n in which: guarded("open " + n, chromium(n))
for n in ("safari", "chrome+doh", "firefox+doh"):
    if "new" in which: guarded("new " + n, fresh(n))
for n in ("chrome", "firefox", "safari"):
    if "403" in which: guarded("403 " + n, fresh(n, 47200))
print(sh("scutil --proxy; sudo pfctl -s info 2>/dev/null | head -2"))
A
cd "$GITHUB_WORKSPACE"; PYTHONPATH=/tmp/py PYTHONUNBUFFERED=1 /tmp/v/bin/python /tmp/py/e.py $ID $WHICH
kill %1
