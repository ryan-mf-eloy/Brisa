sw_vers -productVersion
t() { curl -m 6 -so /dev/null -w "$1: %{time_total} %{errormsg}\n" https://1.1.1.1; }
r() { printf "$2" > /tmp/r; sudo pfctl -q -a com.apple/x -f /tmp/r 2>/dev/null; t "$1"; sudo pfctl -q -a com.apple/x -F rules 2>/dev/null; }
sudo pfctl -q -E 2>/dev/null; t open
r "return" "block return quick from any to 1.1.1.1\n"
r "return out" "block return out quick from any to 1.1.1.1\n"
r "return-rst out" "block return-rst out quick proto tcp from any to 1.1.1.1\n"
r "return-icmp out" "block return-icmp out quick proto tcp from any to 1.1.1.1\n"
r "return-icmp host" "block return-icmp(host-prohib) out quick from any to 1.1.1.1\n"
r "drop" "block drop out quick from any to 1.1.1.1\n"
r "route-to lo0" "pass out quick route-to (lo0 127.0.0.1) proto tcp from any to 1.1.1.1\n"
r "rdr" "rdr pass on lo0 proto tcp from any to 1.1.1.1 -> 127.0.0.1 port 9\npass out quick route-to lo0 proto tcp from any to 1.1.1.1 keep state\n"
sudo pfctl -q -F all -a com.apple/x 2>/dev/null; sudo route -n add -host 1.1.1.1 127.0.0.1 -reject; t "route reject"; sudo route -n delete -host 1.1.1.1; t "open again"
echo "=== chrome on this machine"
cat > /tmp/z.py <<'P'
import sys, time; sys.path.insert(0, "Tools"); import check_block as c
c.run("sudo safaridriver --enable")
for name in ("chrome", "safari"):
    t = time.time()
    try:
        b = c.Browser(name); print(name, "opened", round(time.time() - t)); print(b.visit(c.OTHER), round(time.time() - t)); print(b.visit("https://m.youtube.com/"), round(time.time() - t)); print(b.visit(c.SITE), round(time.time() - t)); b.close()
    except Exception as e: print(name, str(e)[:300], round(time.time() - t))
    c.run("mkdir -p out/pictures; screencapture -x out/pictures/%s.png; pkill -9 -f 'Google Chrome'; pkill -9 -x Safari" % name)
P
timeout 400 python3 /tmp/z.py || perl -e 'alarm 400; exec @ARGV' python3 /tmp/z.py
