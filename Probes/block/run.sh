sw_vers; sysctl -n machdep.cpu.brand_string hw.model; csrutil status
for a in "Google Chrome" "Microsoft Edge" Firefox Safari; do echo "$a $(defaults read "/Applications/$a.app/Contents/Info" CFBundleShortVersionString)"; done
env | grep -i -E 'driver' ; which chromedriver geckodriver msedgedriver safaridriver
networksetup -listallnetworkservices; networksetup -listlocations
scutil --dns | head -60; echo "== proxy"; scutil --proxy; echo "== nwi"; scutil --nwi; 
sudo pfctl -s info | head -3; sudo pfctl -sr; sudo pfctl -s Anchors; cat /etc/pf.conf | grep -v '^#'
cat /etc/hosts; ls -la /etc/resolver 2>&1
plutil -p /Library/Preferences/SystemConfiguration/preferences.plist > out/preferences.txt; head -c 6000 out/preferences.txt
echo "== scutil prefs"; printf 'help\nlist\nquit\n' | scutil --prefs 2>&1 | head -60
ls /usr/sbin/httpd /usr/bin/python3 /usr/bin/perl /usr/bin/ruby /usr/bin/nc
dig +short youtube.com A; dig +short youtube.com AAAA; dig +short youtube.com TYPE65; dig +short www.youtube.com TYPE65; dig +short www.google.com TYPE65
python3 -m venv /tmp/v && /tmp/v/bin/pip -q install selenium 2>&1 | tail -1
sudo safaridriver --enable
mkdir -p /tmp/py; cat > /tmp/py/lib.py <<'LIB'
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
cat > /tmp/py/apply.sh <<'APPLY'
set -e
H=/etc/hosts
cp -p $H /tmp/hosts.saved
python3 - >> $H <<'P'
site="youtube.com"
names=[site]+[u+site for u in ["www.","m.","mobile.","web.","app.","login."]]+["youtu.be","music.youtube.com","youtubei.googleapis.com","youtube-nocookie.com","www.youtube-nocookie.com"]
print("# Brisa blocked sites, begin\n# site youtube.com")
for n in names: print("0.0.0.0 "+n); print(":: "+n)
print("# Brisa blocked sites, end")
P
dscacheutil -flushcache; killall -HUP mDNSResponder || true
APPLY
cat > /tmp/py/a.py <<'A'
from lib import *
names = ["chrome", "chrome+doh", "chrome+off", "edge", "edge+doh", "firefox", "firefox+doh", "safari"]
before = {}
for n in names:
    try:
        before[n] = d = start(n); 
        r = visit(d, SITES[0]); show("before " + n, r); print("   ", n, proto(d), fetch(d))
    except Exception as e: print("cannot start", n, str(e)[:300])
time.sleep(6)
for n, d in before.items(): print("   after 6 s", n, fetch(d))
shot("a0-before")
print(sh("sudo sh /tmp/py/apply.sh")); t0 = time.time()
print(sh("dscacheutil -q host -a name www.youtube.com; dscacheutil -q host -a name studio.youtube.com; curl -m 6 -sS -o /dev/null -w '%{http_code} %{remote_ip}' https://www.youtube.com"))
print("== the tab that was already open")
for wait in (0, 20, 45, 90):
    time.sleep(max(0, wait - (time.time() - t0)))
    for n, d in before.items(): print("   %3d s" % (time.time() - t0), n, fetch(d), flush=True)
for n, d in before.items():
    for u in SITES[:7]: show("was open " + n, visit(d, u))
    show("was open " + n, visit(d, OTHER[0]))
shot("a1-was-open")
for d in before.values(): quit(d)
print("== opened after")
for n in names:
    try: d = start(n)
    except Exception as e: print("cannot start", n, str(e)[:200]); continue
    for u in SITES + OTHER: show("new " + n, visit(d, u))
    # A page of another site with a video inside
    try:
        d.get("https://example.com/"); d.execute_script("document.body.innerHTML='<iframe id=v width=560 height=315 src=\"https://www.youtube.com/embed/jNQXAC9IVRw\"></iframe>'"); time.sleep(5)
        d.switch_to.frame(d.find_element(By.ID, "v")); print("   embed", n, d.execute_script("return [location.href, document.title, document.body.innerText.slice(0,60)]"))
    except Exception as e: print("   embed", n, "ERR", str(e).split("\n")[0][:100])
    shot("a2-" + n); quit(d)
print(sh("sudo cp -p /tmp/hosts.saved /etc/hosts; sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder"))
A
cd "$GITHUB_WORKSPACE"; PYTHONPATH=/tmp/py PYTHONUNBUFFERED=1 /tmp/v/bin/python /tmp/py/a.py
