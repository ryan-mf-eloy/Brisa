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
        d = webdriver.Safari(options=o)
    d.set_page_load_timeout(20); d.set_script_timeout(15)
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
    try: d.quit()
    except Exception: pass

LIB
cat > /tmp/py/tool.swift <<'TOOL'
import Foundation
import SystemConfiguration
import CFNetwork
// tool set UUID JSON | tool get UUID | tool proxies | tool url URL...
let a = CommandLine.arguments
switch a[1] {
case "set", "get":
    let p = SCPreferencesCreate(nil, "probe" as CFString, nil)!
    let path = "/NetworkServices/\(a[2])/Proxies" as CFString
    if a[1] == "get" { print((SCPreferencesPathGetValue(p, path) as NSDictionary?) ?? [:]); break }
    let o = try! JSONSerialization.jsonObject(with: Data(a[3].utf8)) as! NSDictionary
    print("set", SCPreferencesPathSetValue(p, path, o), SCPreferencesCommitChanges(p), SCPreferencesApplyChanges(p))
case "proxies": print(CFNetworkCopySystemProxySettings()!.takeRetainedValue())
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
        text = data.decode("latin1"); line = text.split("\r\n")[0]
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
cat > /tmp/py/served.pac <<P
function FindProxyForURL(url, host) {
  var names = ["youtube.com", "youtu.be", "youtube-nocookie.com", "youtubekids.com", "youtubei.googleapis.com", "ytimg.com", "googlevideo.com"];
  host = host.toLowerCase();
  for (var i = 0; i < names.length; i++) {
    var n = names[i];
    if (host == n || (host.length > n.length && host.substring(host.length - n.length - 1) == "." + n)) return "ANSWER";
  }
  return "DIRECT";
}
P
cp /tmp/py/served.pac /tmp/py/template.pac; echo 403 > /tmp/py/mode; : > /tmp/py/srv.log
python3 /tmp/py/srv.py & 
ID=$(plutil -convert json -o - /Library/Preferences/SystemConfiguration/preferences.plist | python3 -c "import json,sys;print(list(json.load(sys.stdin)['NetworkServices'])[0])"); echo "service $ID"
cat > /tmp/py/c.py <<'A'
from lib import *
ID = sys.argv[1]
base = {"ExceptionsList": ["*.local", "169.254/16"], "FTPPassive": 1}
def put(d): print("   ", sh("sudo /tmp/py/tool set %s '%s'" % (ID, json.dumps(d))))
def answer(a, mode): open("/tmp/py/served.pac", "w").write(open("/tmp/py/template.pac").read().replace("ANSWER", a)); open("/tmp/py/mode", "w").write(mode); open("/tmp/py/srv.log", "w").close()
def logs(n=14): print("\n".join("      srv " + l for l in open("/tmp/py/srv.log").read().split("\n")[:n] if l), flush=True)
def one(tag, url):
    print("==", tag, flush=True)
    s = start("safari"); r = visit(s, SITES[0]); print("   before safari", r["open"])
    put({**base, "ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": url}) if url else None
    time.sleep(2)
    print(sh("/tmp/py/tool url https://www.youtube.com/ https://studio.youtube.com/ https://example.com/"), flush=True)
    logs()
    for i in range(2): print("   open safari fetch", fetch(s), flush=True); time.sleep(3)
    for u in (SITES[0], SITES[6]): r = visit(s, u); show("was open safari", r); print("       ", r["body"])
    quit(s); s = start("safari")
    for u in (SITES[0], SITES[6], OTHER[0]): show("new safari", visit(s, u))
    quit(s); logs(30)
n = 0
for a, mode in (("PROXY 127.0.0.1:9", "403"), ("PROXY 127.0.0.1:47200", "403"), ("PROXY 127.0.0.1:47200", "407"), ("PROXY 127.0.0.1:47200", "502"), ("PROXY 127.0.0.1:47200", "200close"), ("PROXY 127.0.0.1:47200", "200alert"), ("SOCKS 127.0.0.1:9", "403")):
    n += 1; answer(a, mode); one("PAC " + a + " " + mode, "http://127.0.0.1:47200/pac%d" % n)
    if n == 1: print(sh("log show --last 90s --style compact --predicate 'process == \"tool\" AND (eventMessage CONTAINS[c] \"proxy\" OR eventMessage CONTAINS[c] \"pac\")' | cut -c1-260 | tail -25"))
put(base); time.sleep(2)
def supplemental(port): 
    names = "youtube.com youtu.be youtube-nocookie.com youtubekids.com ytimg.com googlevideo.com"
    print(sh("""sudo scutil <<E
d.init
d.add SupplementalMatchDomains * %s
d.add HTTPEnable # 1
d.add HTTPProxy 127.0.0.1
d.add HTTPPort # %d
d.add HTTPSEnable # 1
d.add HTTPSProxy 127.0.0.1
d.add HTTPSPort # %d
set State:/Network/Service/org.brisa.probe/Proxies
quit
E
sleep 1; scutil --proxy""" % (names, port, port)))
answer("DIRECT", "403")
supplemental(9); one("supplemental closed", None)
supplemental(47200); one("supplemental 403", None)
x = start("chrome"); show("supplemental chrome", visit(x, SITES[0])); quit(x)
x = start("firefox"); show("supplemental firefox", visit(x, SITES[0])); quit(x)
print(sh("""printf 'remove State:/Network/Service/org.brisa.probe/Proxies\nquit\n' | sudo scutil; sleep 1; scutil --proxy; /tmp/py/tool url https://www.youtube.com/"""))
A
cd "$GITHUB_WORKSPACE"; PYTHONPATH=/tmp/py PYTHONUNBUFFERED=1 /tmp/v/bin/python /tmp/py/c.py $ID
kill %1
