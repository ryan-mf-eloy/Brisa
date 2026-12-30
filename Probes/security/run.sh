python3 - <<'P'
p='BrisaCore/Sources/BrisaCore/MalwareRules.swift'
s=open(p).read()
s=s.replace('        private let most: Int\n        private let share: Int\n        private var each','        let most: Int\n        let share: Int\n        var each')
a='            guard !effort.stopped else { return Answer(names: [], whole: false) }\n'
assert a in s
s=s.replace(a,a+'''            if let worst = effort.each.max(by: { $0.value < $1.value }), Double(worst.value) / Double(effort.share) > 0.02 || Double(effort.spent) / Double(effort.most) > 0.06 {
                let owner = rules.first { "\\($0.condition)".contains("(\\(worst.key))") || "\\($0.condition)".contains("\\(worst.key)") }?.name ?? "?"
                print("Effort: all \\(Double(effort.spent) / Double(effort.most)) one \\(Double(worst.value) / Double(effort.share)) pattern \\(worst.key) \\(patterns[worst.key].forms.count) forms, size \\(data.count) \\(owner)")
            }
''')
open(p,'w').write(s)
P
export BRISA_CORPUS="/usr/libexec:/usr/bin"
swift build --package-path BrisaCore --build-tests 2>&1 | grep -E "error" ; swift test --package-path BrisaCore --filter testScriptsOfThisMachine > /tmp/o.txt 2>&1; grep -E "Corpus:" /tmp/o.txt | cut -c1-300; grep -c Effort /tmp/o.txt; grep Effort /tmp/o.txt | sort -t' ' -k5 -rn | head -25; grep Effort /tmp/o.txt | sort -t' ' -k3 -rn | head -10
grep Effort /tmp/o.txt | awk '{print $7,$NF}' | sort | uniq -c | sort -rn | head
python3 - <<'P'
import re,collections
t=open('/private/var/protected/xprotect/XProtect.bundle/Contents/Resources/XProtect.yara',encoding='utf8',errors='replace').read()
names=collections.Counter(l.split()[-1] for l in open('/tmp/o.txt') if l.startswith('Effort'))
for r in re.split(r'(?m)^(?=(?:private |global )*rule )',t):
    n=re.match(r'(?:private |global )*rule\s+(\w+)',r)
    if n and n.group(1) in dict(names.most_common(4)): print('=====',names[n.group(1)],'\n'.join(l[:400] for l in r.split('\n')[:40]))
P
