#!/usr/bin/env python3
"""Proves Block on the real files, network and browsers of a disposable Mac.

    Tools/check_block.py FOLDER [locations]

FOLDER has the scripts written by `BlockPlanTests.testScriptsForTheSystem`: apply.sh, remove.sh, first.sh, timed.sh and
long.sh. With "locations", only the part about two locations of the network runs.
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


def networks():
    with open(PREFERENCES, "rb") as file: return plistlib.load(file)["NetworkServices"]


def locations(script, timed):
    """Two locations with the same names, one with an automatic proxy of its own, wherever the Mac is and goes."""
    print("== Two locations", flush=True)
    folder, own = "/Library/PrivilegedHelperTools/org.brisa.blocker", "http://127.0.0.1:9/corp.pac"
    home, work, first = run("networksetup -getcurrentlocation"), "Brisa test", networks()

    def go(place):
        if run("networksetup -getcurrentlocation") != place: run("sudo networksetup -switchtolocation '%s'" % place, True)
        time.sleep(4)

    def ours(which):
        """How many networks at home, or in the other location, have the file of Brisa."""
        found = [v for k, v in networks().items() if (k in first) == (which == home)]
        return sum(v.get("Proxies", {}).get("ProxyAutoConfigURLString", "").startswith("data:") for v in found), len(found)

    def back(tag):
        time.sleep(1)
        now = networks()
        expect("%s: every network as before" % tag, now == before, "" if now == before else {k: v.get("Proxies") for k, v in now.items()})
        expect("%s: nothing left" % tag, not os.path.exists(folder))

    try:
        run("sudo networksetup -createlocation '%s' populate" % work, True)
        go(work)
        name = run("networksetup -listallnetworkservices").split("\n")[1]
        # One more at work, without any setting of proxies, so that there is something to write there too.
        run("sudo networksetup -createnetworkservice 'Second' '%s'" % name)
        second = next(k for k, v in networks().items() if v.get("UserDefinedName") == "Second")
        run("printf 'remove /NetworkServices/%s/Proxies\ncommit\napply\n' | sudo scutil --prefs" % second)
        run("sudo networksetup -setautoproxyurl '%s' %s" % (name, own), True)
        before = networks()
        expect("a network without any setting of proxies", "Proxies" not in before[second], before[second].get("Proxies"))
        expect("the same name in both", sum(v.get("UserDefinedName") == name for v in before.values()) == 2, name)
        mine = next(k for k, v in before.items() if v.get("Proxies", {}).get("ProxyAutoConfigURLString") == own)
        kept = lambda: networks()[mine].get("Proxies") == before[mine].get("Proxies")
        for kind in ("apply", "long"):
            for here, there in ((work, work), (home, work), (work, home)):
                tag = "%s, %s to %s" % (kind, here, there)
                go(here); text = script(kind)
                expect("%s: the proxy of the other location is not touched" % tag, kept() and "refused" not in text, text)
                count, total = ours(home)
                expect("%s: home has the file%s" % (tag, "" if kind == "apply" or here == home else " only when the Mac is there"),
                       count == (total if kind == "apply" or here == home else 0), count)
                if there != here:
                    go(there)
                    for _ in range(20):
                        if ours(there)[0]: break
                        time.sleep(1)
                    expect("%s: the location it went to has the file" % tag, ours(there)[0] > 0 and kept(), ours(there))
                    # The item follows the file it writes. It has to stop by itself.
                    runs = lambda: run("launchctl print system/org.brisa.blocker | sed -n 's/^.runs = //p'")
                    time.sleep(15); count = runs(); time.sleep(25)
                    expect("%s: the item does not call itself" % tag, count == runs(), "%s, %s" % (count, runs()))
                script("remove"); back(tag)

        go(home); timed()
        go(work)
        for _ in range(40):
            if not os.path.exists(folder): break
            time.sleep(4)
        back("over in the other location")

        # macOS says yes and does nothing.
        script("apply"); during = networks()
        run("sudo chflags uchg " + PREFERENCES)
        text = script("remove")
        expect("refused: it is said", "settings back" in text, text)
        expect("refused: nothing is forgotten", networks() == during and os.path.exists(folder + "/networks"))
        run("sudo chflags nouchg " + PREFERENCES)
        run("sudo launchctl kickstart system/org.brisa.blocker")
        for _ in range(20):
            if not os.path.exists(folder): break
            time.sleep(2)
        back("refused and tried again")
    finally:
        run("sudo chflags nouchg %s; sudo sh '%s/remove.sh'" % (PREFERENCES, sys.argv[1]))
        go(home); run("sudo networksetup -deletelocation '%s'" % work)
        extra = [k for k in networks() if k not in first]
        run("printf '%s\ncommit\napply\n' | sudo scutil --prefs" % "\n".join("remove /NetworkServices/" + k for k in extra))
        for _ in range(20):
            if run("curl -m 4 -so /dev/null -w '%{http_code}' https://www.apple.com") == "200": break
            time.sleep(2)
        expect("the machine as it was", networks() == first and run("networksetup -getcurrentlocation") == home)


def each(names, closed, tag):
    for name in names:
        try: browser = Browser(name)
        except Exception as error: expect("%s opens" % name, False, error); continue
        look(browser, closed, tag)
        browser.close()


def online(address):
    """The same address without the browser and without any proxy."""
    return run("curl --noproxy '*' -m 8 -so /dev/null -w '%%{http_code}' '%s'" % address) not in ("", "000")


def opens(browser, address):
    """Whether it opens while the network works. The one of a test machine stops now and then, also with nothing blocked, and
    a try made then says nothing. With the network there, the browser has one more try and no other."""
    for _ in range(8):
        opened, detail = browser.visit(address)
        if opened: return opened, detail
        if online(address): return browser.visit(address)
        print("       the machine has no network", flush=True)
        time.sleep(5)
    return opened, detail


def look(browser, closed, tag):
    for address in DOORS if closed else DOORS[:1]:
        opened, detail = browser.visit(address) if closed else opens(browser, address)
        expect("%s, %s: %s is %s" % (tag, browser.name, address.split("/")[2], "closed" if closed else "open"), opened != closed, detail)
    opened, detail = opens(browser, OTHER)
    expect("%s, %s: another site opens" % (tag, browser.name), opened, detail)


def main():
    if not os.environ.get("CI"): raise SystemExit("Only for a disposable test machine.")
    folder, names = sys.argv[1], os.environ.get("BRISA_BROWSERS", "chrome edge firefox safari").split()
    script = lambda name: run("sudo sh '%s/%s.sh' 2>&1" % (folder, name))

    def timed():
        # The time of the file counts from when it was written. Here it ends soon after it starts.
        text = open(folder + "/timed.sh").read()
        text = re.sub(r"(?m)^(site \S+) \d+$", lambda line: "%s %d" % (line[1], time.time() + 60), text)
        text = text.replace("<integer>900</integer>", "<integer>20</integer>")
        open(folder + "/timed.sh", "w").write(text)
        print(script("timed"))

    def end():
        print("Everything holds" if not failures else "error: %d checks failed: %s" % (len(failures), "; ".join(failures)))
        sys.exit(1 if failures else 0)

    if sys.argv[2:] == ["locations"]:
        locations(script, timed)
        end()
    run("sudo safaridriver --enable")
    before = snapshot()

    print("== Browsers with the site open", flush=True)
    live = []
    for name in names:
        try: browser = Browser(name)
        except Exception as error: expect("%s opens" % name, False, error); continue
        opened, detail = opens(browser, SITE)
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
        timed()
        expect("the timed list blocks", run("dscacheutil -q host -a name www.youtube.com | grep -c 0.0.0.0") == "1")
        for _ in range(50):
            if not os.path.exists("/Library/PrivilegedHelperTools/org.brisa.blocker"): break
            time.sleep(4)
        time.sleep(2)
        same({key: before[key] for key in before if key not in ("firewall", "file")}, "over")

    locations(script, timed)
    end()


if __name__ == "__main__": main()
