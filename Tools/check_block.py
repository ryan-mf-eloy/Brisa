#!/usr/bin/env python3
"""Proves Block on the real files, network and browsers of a disposable Mac.

    Tools/check_block.py FOLDER

FOLDER has the scripts written by `BlockPlanTests.testScriptsForTheSystem`: apply.sh, remove.sh, first.sh and timed.sh.
They run with sudo and change the machine, so this program refuses to start outside a test machine. It speaks with the
browsers through their own drivers, which the test machines have, and needs nothing else.
"""
import json, os, plistlib, re, socket, subprocess, sys, tempfile, time, urllib.request

SITE, OTHER = "https://www.youtube.com/", "https://example.com/"
DOORS = ["https://www.youtube.com/", "https://youtube.com/", "https://studio.youtube.com/", "https://music.youtube.com/",
         "https://youtu.be/jNQXAC9IVRw", "https://i.ytimg.com/vi/jNQXAC9IVRw/default.jpg"]
DNS = {"dns_over_https.mode": "secure", "dns_over_https.templates": "https://cloudflare-dns.com/dns-query"}
PREFERENCES = "/Library/Preferences/SystemConfiguration/preferences.plist"
STORE = "State:/Network/Service/org.brisa.blocker.1/Proxies"
failures = []


def run(command, check=False):
    answer = subprocess.run(command, shell=True, capture_output=True, text=True)
    if check and answer.returncode: raise SystemExit("%s\n%s%s" % (command, answer.stdout, answer.stderr))
    return answer.stdout.strip()


def expect(what, passed, detail=""):
    print("  %s %s%s" % ("ok  " if passed else "FAIL", what, "  " + str(detail)[:700] if detail else ""), flush=True)
    if not passed: failures.append(what)


class Browser:
    """One window of a real browser. A plus after the name turns secure DNS on."""
    drivers = {"chrome": ("CHROMEWEBDRIVER", "chromedriver", "--port=%d"), "edge": ("EDGEWEBDRIVER", "msedgedriver", "--port=%d"),
               "firefox": ("GECKOWEBDRIVER", "geckodriver", "--port=%d"), "safari": ("", "safaridriver", "-p %d")}

    def __init__(self, name):
        self.name, kind = name, name.rstrip("+")
        variable, program, option = self.drivers[kind]
        with socket.socket() as free: free.bind(("127.0.0.1", 0)); port = free.getsockname()[1]
        path = os.path.join(os.environ.get(variable, ""), program) if os.environ.get(variable) else program
        self.driver = subprocess.Popen([path] + (option % port).split(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.root, self.session = "http://127.0.0.1:%d" % port, None
        wanted = {"pageLoadStrategy": "eager", "timeouts": {"pageLoad": 25000, "script": 12000}}
        if kind in ("chrome", "edge"):
            options = {"args": ["--user-data-dir=" + tempfile.mkdtemp(), "--no-first-run"]}
            if name.endswith("+"): options["localState"] = DNS
            wanted.update({"browserName": "chrome", "goog:chromeOptions": options} if kind == "chrome"
                          else {"browserName": "MicrosoftEdge", "ms:edgeOptions": options})
        elif kind == "firefox":
            # The driver turns the proxy of the system off. People have it on.
            options = {"network.proxy.type": 5}
            if name.endswith("+"): options.update({"network.trr.mode": 3, "network.trr.uri": DNS["dns_over_https.templates"]})
            wanted.update({"browserName": "firefox", "moz:firefoxOptions": {"prefs": options}})
        else: wanted["browserName"] = "safari"
        for attempt in range(8):
            time.sleep(1 + attempt)
            try:
                self.session = self.ask("POST", "/session", {"capabilities": {"alwaysMatch": wanted}}, 100)["sessionId"]
                return
            except Exception as error: last = error
        self.close()
        raise RuntimeError("%s did not open: %s" % (name, str(last)[:200]))

    def ask(self, method, path, body=None, wait=45):
        base = self.root + (("/session/" + self.session) if self.session else "") + path
        request = urllib.request.Request(base, None if body is None else json.dumps(body).encode(), {"Content-Type": "application/json"}, method=method)
        # Straight to the driver, whatever the proxy of the machine.
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            with opener.open(request, timeout=wait) as answer: return json.load(answer)["value"]
        except urllib.error.HTTPError as error:
            raise RuntimeError(json.loads(error.read() or b"{}").get("value", {}).get("message", "error")[:200])

    def fetch(self):
        """A new request from the page that is open. Nothing saved by the site can answer it."""
        try:
            return self.ask("POST", "/execute/async", {"args": [], "script": """const done = arguments[arguments.length - 1];
                fetch('/robots.txt?' + Date.now(), {cache: 'no-store'}).then(r => done('HTTP ' + r.status), e => done('no answer'))"""})
        except Exception as error: return "no answer: " + str(error)[:80]

    def visit(self, address):
        """Whether the site answered. A page that the site saved in the browser may still appear, and says that it is offline."""
        try: self.ask("POST", "/url", {"url": address + ("&" if "?" in address else "?") + "b=%d" % (time.time() * 1000)})
        except Exception: pass
        try:
            href, title = self.ask("POST", "/execute/sync", {"script": "return [location.href, document.title]", "args": []})
        except Exception as error: return False, str(error)[:80]
        if not href.startswith("http") or "Problem loading" in title: return False, "error page"
        answer = self.fetch()
        return answer.startswith("HTTP"), "%s, %s" % (title[:30], answer)

    def close(self):
        try: self.ask("DELETE", "", wait=15)
        except Exception: pass
        self.driver.terminate()
        time.sleep(1)


def hidden():
    """The connections of Safari that the firewall does not see, as `Flow.isHidden` reads them."""
    lines = run("nettop -L 1 -n -x -J state 2>/dev/null").split("\n")
    found, safari = set(), False
    for line in lines:
        if "<->" not in line: safari = line.startswith("com.apple.WebKi")
        elif safari and line.startswith("quic"): found.add(line.split(",")[0])
    return found


def snapshot():
    """What the removal has to give back."""
    status = os.stat("/etc/hosts")
    with open(PREFERENCES, "rb") as file: services = plistlib.load(file)["NetworkServices"]
    return {
        "hosts": open("/etc/hosts", "rb").read(), "file": (oct(status.st_mode), status.st_uid, status.st_gid, status.st_mtime),
        "networks": services, "proxies": run("scutil --proxy"), "store": run("echo 'list .*brisa.*' | scutil"),
        # macOS keeps the name of an anchor until it restarts, so what counts is what is inside.
        "firewall": run("sudo pfctl -s References 2>/dev/null; sudo pfctl -s info 2>/dev/null | grep -o 'Status: [A-Za-z]*'; "
                        "for a in org.brisa.blocker org.brisa.blocker.open; do sudo pfctl -a com.apple/$a -sr 2>/dev/null; done"),
        "files": run("ls -d /Library/PrivilegedHelperTools /Library/PrivilegedHelperTools/* /Library/LaunchDaemons/org.brisa* /etc/pf.anchors/org.brisa* /etc/hosts* 2>/dev/null"),
        "item": run("launchctl print system/org.brisa.blocker 2>&1 | head -1 | cut -c1-20")}


def same(before, tag):
    after = snapshot()
    for key in before: expect("%s: %s as before" % (tag, key), before[key] == after[key], "" if before[key] == after[key] else "%s -> %s" % (str(before[key])[-300:], str(after[key])[-300:]))


def each(names, closed, tag):
    for name in names:
        try: browser = Browser(name)
        except Exception as error: expect("%s opens" % name, False, error); continue
        look(browser, closed, tag)
        browser.close()


def look(browser, closed, tag):
    for address in DOORS if closed else DOORS[:1]:
        opened, detail = browser.visit(address)
        expect("%s, %s: %s is %s" % (tag, browser.name, address.split("/")[2], "closed" if closed else "open"), opened != closed, detail)
    opened, detail = browser.visit(OTHER)
    expect("%s, %s: another site opens" % (tag, browser.name), opened, detail)


def main():
    if not os.environ.get("CI"): raise SystemExit("Only for a disposable test machine.")
    folder, names = sys.argv[1], os.environ.get("BRISA_BROWSERS", "chrome edge firefox safari").split()
    script = lambda name: run("sudo sh '%s/%s.sh' 2>&1" % (folder, name))
    run("sudo safaridriver --enable")
    before = snapshot()

    print("== Browsers with the site open", flush=True)
    live = []
    for name in names:
        try: browser = Browser(name)
        except Exception as error: expect("%s opens" % name, False, error); continue
        opened, detail = browser.visit(SITE)
        expect("before, %s: the site opens" % name, opened, detail)
        live.append(browser)
    quic = hidden()
    start = time.time(); print(script("apply"), "applied in %.1f s" % (time.time() - start))
    expect("a blocked address does not answer", run("curl -m 5 -so /dev/null -w '%{http_code}' https://1.1.1.1") == "000")
    for browser in live:
        if browser.name == "safari" and browser.fetch().startswith("HTTP"):
            # Safari keeps HTTP/3 inside itself, where the firewall does not see it. Brisa has to know and say it.
            left = hidden() & quic
            expect("the page that was open, safari: Brisa sees the connection that is left", left, sorted(left)[:3])
            browser.close()
            each(["safari"], True, "reopened")
            continue
        expect("the page that was open, %s: no new request" % browser.name, not browser.fetch().startswith("HTTP"))
        look(browser, True, "was open")
        browser.close()

    print("== Browsers opened after, with secure DNS where there is one", flush=True)
    each([name + "+" if name != "safari" else name for name in names], True, "after")
    expect("Apple still answers", run("curl -m 8 -so /dev/null -w '%{http_code}' https://www.apple.com") == "200")

    print("== As after a restart", flush=True)
    run("sudo launchctl bootout system/org.brisa.blocker; printf 'remove %s\\nquit\\n' | sudo scutil; sudo pfctl -q -a com.apple/org.brisa.blocker -F rules" % STORE)
    expect("macOS forgot", "No such key" in run("echo 'get %s' | scutil" % STORE))
    run("sudo launchctl bootstrap system /Library/LaunchDaemons/org.brisa.blocker.plist"); time.sleep(4)
    each(names, True, "restarted")

    print("== Taken out", flush=True)
    print(script("remove")); time.sleep(2)
    same(before, "removed")
    each(names, False, "removed")

    print("== A list of the first version", flush=True)
    script("first")
    expect("the first version blocks", run("dscacheutil -q host -a name www.youtube.com | grep -c 0.0.0.0") == "1")
    # One right after the other: the item of the system starts in the middle and may not bring anything back.
    for _ in range(3): script("apply"); script("remove")
    time.sleep(2)
    same({key: before[key] for key in before if key not in ("firewall", "file")}, "upgraded and removed")

    if os.path.exists(folder + "/timed.sh"):
        print("== A list that ends by itself", flush=True)
        # The time of the file counts from when it was written. Here it ends soon after it starts.
        text = open(folder + "/timed.sh").read()
        text = re.sub(r"(?m)^(site \S+) \d+$", lambda line: "%s %d" % (line[1], time.time() + 60), text)
        text = text.replace("<integer>900</integer>", "<integer>20</integer>")
        open(folder + "/timed.sh", "w").write(text)
        print(script("timed"))
        expect("the timed list blocks", run("dscacheutil -q host -a name www.youtube.com | grep -c 0.0.0.0") == "1")
        for _ in range(50):
            if not os.path.exists("/Library/PrivilegedHelperTools/org.brisa.blocker"): break
            time.sleep(4)
        time.sleep(2)
        same({key: before[key] for key in before if key not in ("firewall", "file")}, "over")

    print("Everything holds" if not failures else "error: %d checks failed: %s" % (len(failures), "; ".join(failures)))
    sys.exit(1 if failures else 0)


if __name__ == "__main__": main()
