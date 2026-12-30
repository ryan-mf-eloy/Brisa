mkdir -p out/scripts
BRISA_TIMED=600 BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'BlockPlanTests' 2>&1 | grep -E 'error|Executed|failed|skipped'
# The timed list starts to count when it is used, so its time is written again.
sw_vers -productVersion
export CI=1
python3 - <<'P' 
import re,time
p='out/scripts/timed.sh'; s=open(p).read()
P
sudo nettop -L 1 -n -x -J state 2>/dev/null | head -5
python3 Tools/check_block.py "$PWD/out/scripts"
echo "exit $?"
ls -la /etc/hosts* /Library/PrivilegedHelperTools 2>&1
