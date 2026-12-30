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
swiftc -O /tmp/py/tool.swift -o /tmp/py/tool 2>&1 | grep error
sudo mkdir -p /Library/Brisa; 
pac() { cat > /tmp/py/$1.pac <<P
function FindProxyForURL(url, host) {
  var names = ["youtube.com", "youtu.be", "youtube-nocookie.com", "youtubekids.com", "youtubei.googleapis.com", "ytimg.com", "googlevideo.com"];
  host = host.toLowerCase();
  for (var i = 0; i < names.length; i++) {
    var n = names[i];
    if (host == n || (host.length > n.length && host.substring(host.length - n.length - 1) == "." + n)) return "PROXY 127.0.0.1:$2";
  }
  return "DIRECT";
}
P
sudo cp /tmp/py/$1.pac /Library/Brisa/$1.pac; sudo chmod 644 /Library/Brisa/*.pac; }
pac closed 9; pac served 47113
sudo tee /Library/Brisa/serve.sh > /dev/null <<'S'
IFS= read -r line
while IFS= read -r -t 5 rest; do [ -z "$(printf %s "$rest" | tr -d '\r')" ] && break; done
case "$line" in
"GET /closed.pac"*) F=/Library/Brisa/closed.pac;;
"GET /served.pac"*) F=/Library/Brisa/served.pac;;
*) printf 'HTTP/1.1 403 Blocked by Brisa\r\nContent-Type: text/plain\r\nContent-Length: 17\r\nConnection: close\r\n\r\nBlocked by Brisa\n'; exit 0;;
esac
printf 'HTTP/1.1 200 OK\r\nContent-Type: application/x-ns-proxy-autoconfig\r\nContent-Length: %d\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n' "$(wc -c < "$F")"
cat "$F"
S
sudo tee /Library/LaunchDaemons/org.brisa.probe.plist > /dev/null <<'S'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>org.brisa.probe</string>
<key>ProgramArguments</key><array><string>/bin/sh</string><string>/Library/Brisa/serve.sh</string></array>
<key>UserName</key><string>nobody</string>
<key>inetdCompatibility</key><dict><key>Wait</key><false/></dict>
<key>Sockets</key><dict><key>Listeners</key><dict><key>SockNodeName</key><string>127.0.0.1</string><key>SockServiceName</key><string>47113</string></dict></dict>
</dict></plist>
S
sudo launchctl bootstrap system /Library/LaunchDaemons/org.brisa.probe.plist; echo "bootstrap $?"
curl -si http://127.0.0.1:47113/closed.pac | head -8; time (for i in $(seq 1 40); do curl -s -o /dev/null -w '%{http_code} ' http://127.0.0.1:47113/closed.pac; done); echo; curl -s -x 127.0.0.1:47113 -o /dev/null -w '%{http_code} %{http_connect}\n' https://www.youtube.com; curl -s -x 127.0.0.1:47113 http://www.youtube.com
sudo launchctl print system/org.brisa.probe | grep -E 'state|runs|pid|last exit' | head
ID=$(plutil -convert json -o - /Library/Preferences/SystemConfiguration/preferences.plist | python3 -c "import json,sys;print(list(json.load(sys.stdin)['NetworkServices'])[0])"); echo "service $ID"
/tmp/py/tool get $ID
cat > /tmp/py/b.py <<'A'
from lib import *
import base64
ID = sys.argv[1]
base = {"ExceptionsList": ["*.local", "169.254/16"], "FTPPassive": 1}
def put(d): print("   ", sh("sudo /tmp/py/tool set %s '%s'" % (ID, json.dumps(d))))
closed = open("/tmp/py/closed.pac").read()
variants = {
  "http-closed": {"ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "http://127.0.0.1:47113/closed.pac"},
  "http-served": {"ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "http://127.0.0.1:47113/served.pac"},
  "file": {"ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "file:///Library/Brisa/closed.pac"},
  "data": {"ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "data:application/x-ns-proxy-autoconfig;base64," + base64.b64encode(closed.encode()).decode()},
  "script": {"ProxyAutoConfigEnable": 1, "ProxyAutoConfigJavaScript": closed},
}
U = [SITES[0], SITES[6], SITES[4], SITES[8], SITES[9]] + OTHER
for v, d in variants.items():
    print("==== variant", v, flush=True)
    live = {}
    for n in ("chrome", "firefox", "safari"):
        try: live[n] = start(n); r = visit(live[n], SITES[0]); print("   before", n, r["open"], proto(live[n]))
        except Exception as e: print("cannot start", n, str(e)[:200])
    put({**base, **d}); t0 = time.time(); time.sleep(1)
    print(sh("/tmp/py/tool url https://www.youtube.com/ http://www.youtube.com/ https://studio.youtube.com/ https://example.com/; curl -m 6 -s -o /dev/null -w 'curl %{http_code}' https://www.youtube.com/"))
    for w in (0, 6, 15):
        time.sleep(max(0, w - (time.time() - t0)))
        print("   %3d s" % (time.time() - t0), {n: fetch(x) for n, x in live.items()}, flush=True)
    for n, x in live.items():
        for u in U[:3] + U[-2:-1]: show("was open " + n, visit(x, u))
        if v == "http-closed": shot("b-open-" + n)
        quit(x)
    for n in ("chrome", "chrome+doh", "firefox", "firefox+doh", "safari") if v.startswith("http") else ("chrome", "firefox", "safari"):
        try: x = start(n)
        except Exception as e: print("cannot start", n, str(e)[:200]); continue
        for u in U: show("new " + n, visit(x, u))
        if v == "http-closed": shot("b-new-" + n)
        quit(x)
    put(base); time.sleep(1)
    print(sh("/tmp/py/tool url https://www.youtube.com/"), sh("/tmp/py/tool get " + ID).replace("\n", " "))
print("==== resolver per domain")
print(sh("""sudo mkdir -p /etc/resolver; printf 'nameserver 127.0.0.1\nport 9\ntimeout 1\n' | sudo tee /etc/resolver/youtube.com > /dev/null; sleep 2; scutil --dns | grep -A6 youtube; 
time dscacheutil -q host -a name studio.youtube.com; curl -m 9 -sS -o /dev/null -w 'curl %{http_code} %{time_total}' https://studio.youtube.com/ ; /tmp/py/tool url https://studio.youtube.com/"""))
for n in ("chrome", "chrome+doh", "firefox", "safari"):
    x = start(n); 
    for u in (SITES[0], SITES[6], OTHER[0]): show("resolver " + n, visit(x, u))
    quit(x)
print(sh("sudo rm -rf /etc/resolver"))
A
cd "$GITHUB_WORKSPACE"; PYTHONPATH=/tmp/py PYTHONUNBUFFERED=1 /tmp/v/bin/python /tmp/py/b.py $ID
