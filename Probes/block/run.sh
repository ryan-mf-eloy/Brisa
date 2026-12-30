mkdir -p out/scripts; export CI=1; sw_vers -productVersion
BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'testScriptsForTheSystem' 2>&1 | grep -E 'error|Executed' | tail -1
S="$PWD/out/scripts"
sudo safaridriver --enable; cat > /tmp/z.py <<'P'
import sys, time, subprocess; sys.path.insert(0, "Tools"); import check_block as c
flows = "sudo nettop -L 1 -n -x -J state 2>/dev/null | awk '/<->/{if(s)print;next}{s=/WebKi/}' | cut -c1-70 | tr '\\n' ' '"
text = open("out/scripts/apply.sh").read(); open("out/scripts/site.sh", "w").write("\n".join(l for l in text.split("\n") if not l.startswith("address ")))
for name in ("apply", "site"):
    print("=====", name); b = c.Browser("safari"); print(b.visit(c.SITE)); time.sleep(3); print(c.run(flows))
    print(c.run("sudo sh out/scripts/%s.sh" % name))
    for i in range(4): print("  ", b.fetch()); time.sleep(2)
    print(b.visit(c.SITE)); print(c.run(flows)); print("other", b.visit(c.OTHER), b.visit("https://www.google.com/")); b.close()
    print(c.run("sudo sh out/scripts/remove.sh; sudo pfctl -s info 2>/dev/null | head -1"))
P
python3 /tmp/z.py
echo "=== all"; python3 Tools/check_block.py "$S" | grep -v '  ok  '
