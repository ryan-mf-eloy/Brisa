export CI=1; sw_vers -productVersion
sudo safaridriver --enable; cat > /tmp/z.py <<'P'
import sys, time, re; sys.path.insert(0, "Tools"); import check_block as c
def flows():
    out = c.run("sudo nettop -L 1 -n -x -J state 2>/dev/null | awk '/<->/{if(s)print;next}{s=/WebKi/}'").split("\n")
    return [l.split(",")[0] for l in out if ":443" in l]
def brief(f): return ", ".join(x.replace("192.168.64.", "") for x in f)
def ips(kinds): return sorted({f.split("<->")[1].rsplit(":", 1)[0] for f in flows() if f.split()[0].rstrip("46") in kinds and re.search(r"<->(142\.25[01]|172\.|192\.178|209\.85|216\.)", f)})
def on(): c.run("""printf 'd.init\nd.add SupplementalMatchDomains * youtube.com youtu.be ytimg.com googlevideo.com\nd.add HTTPSEnable # 1\nd.add HTTPSProxy 127.0.0.1\nd.add HTTPSPort # 9\nset State:/Network/Service/org.brisa.probe/Proxies\nquit\n' | sudo scutil""")
def off(): c.run("printf 'remove State:/Network/Service/org.brisa.probe/Proxies\nquit\n' | sudo scutil")
def proto(b): return b.ask("POST", "/execute/sync", {"script": "return performance.getEntriesByType('navigation')[0].nextHopProtocol", "args": []})
ways = {
  "nothing": ("true", 1, "true"),
  "reject 2": ("sudo route -n add -host %s 127.0.0.1 -reject", 2, "sudo route -n delete -host %s"),
  "reject 5": ("sudo route -n add -host %s 127.0.0.1 -reject", 5, "sudo route -n delete -host %s"),
  "blackhole 3": ("sudo route -n add -host %s 127.0.0.1 -blackhole", 3, "sudo route -n delete -host %s"),
  "alias 2": ("sudo ifconfig lo0 alias %s/32", 2, "sudo ifconfig lo0 -alias %s"),
}
b = c.Browser("safari")
for name, (do, wait, undo) in ways.items():
    print("=====", name, flush=True); off(); time.sleep(2)
    b.visit(c.SITE); time.sleep(2); print(b.visit(c.SITE), proto(b)); time.sleep(3); f = flows(); print("  ", brief(f))
    on(); time.sleep(1); print("   layer on:", b.fetch())
    targets = ips(("quic", "udp", "tcp")); print("   targets", targets)
    print("  ", c.run("; ".join(do % t if "%s" in do else do for t in targets) + " 2>&1").replace("\n", " ")[:200])
    for i in range(2): print("   during:", b.fetch()); 
    time.sleep(wait); c.run("; ".join(undo % t if "%s" in undo else undo for t in targets))
    for i in range(4): print("   after:", b.fetch()); time.sleep(1.5)
    print("  ", brief(flows())); print("   site", b.visit(c.SITE)); print("   other", b.visit(c.OTHER), b.visit("https://www.google.com/"), flush=True)
off(); b.close(); print(c.run("netstat -rn -f inet | head -20; sudo pfctl -s info 2>/dev/null | head -1"))
P
python3 /tmp/z.py
