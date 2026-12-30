#!/usr/bin/env python3
"""Prepares a comparison between the rule engine of Brisa and the real YARA. Run it on a Mac:

    pip3 install yara-python
    python3 Tools/compare_yara.py /tmp/yara
    BRISA_YARA=/tmp/yara swift test --package-path BrisaCore --filter testSameAnswersAsYara

The files are made of random pieces of the rules, so that many of them match. They are not programs and nothing runs them.
"""
import json
import os
import random
import re
import sys

import yara

SOURCE = "/private/var/protected/xprotect/XProtect.bundle/Contents/Resources/XProtect.yara"
random.seed(7)


def fill(pattern):
    """One sequence of bytes that the pattern accepts."""
    out = bytearray()
    while "(" in pattern:
        pattern = re.sub(r"\(([^()]*)\)", lambda m: random.choice(m.group(1).split("|")), pattern)
    for token in re.findall(r"\[[^\]]*\]|[0-9A-Fa-f?]{2}", re.sub(r"\s+(?![^\[]*\])", "", pattern)):
        if token[0] == "[":
            sides = [int(x) for x in re.findall(r"\d+", token)] or [0]
            if token[-2] == "-":
                sides.append(sides[0] + 6000)
            out += os.urandom(random.randint(sides[0], sides[-1]))
        else:
            out.append(int("".join(random.choice("0123456789abcdef") if c == "?" else c for c in token), 16))
    return bytes(out)


def main(folder):
    text = open(SOURCE, encoding="utf8", errors="replace").read()
    os.makedirs(folder + "/files", exist_ok=True)
    open(folder + "/rules.yar", "w").write(text)
    rules = yara.compile(source=text)
    want = {}
    parts = [r for r in re.split(r"(?m)^(?=(?:private |global )*rule )", text) if "strings:" in r]
    heads = [b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe\x00\x00\x00\x02", b"#!/bin/bash\n", b"FasdUAS 1.101.10", b""]
    for number, rule in enumerate(parts):
        rule = re.sub(r"/\*.*?\*/|(?m://[^\n\"]*$)", "", rule, flags=re.S)
        pieces = [fill(x) for x in re.findall(r"\$\w*\s*=\s*\{([^}]*)\}", rule)]
        pieces += [x.encode().decode("unicode_escape").encode("latin1") for x in re.findall(r'\$\w*\s*=\s*"((?:\\.|[^"\\])*)"', rule)]
        for turn in range(6):
            chosen = [p for p in pieces if turn < 3 or random.random() < 0.8]
            random.shuffle(chosen) if turn % 2 else None
            data = random.choice(heads[:2] if turn < 4 else heads)
            for piece in chosen:
                data += os.urandom(random.randint(0, 24)) + piece * random.choice([1, 1, 1, 2, 24])
            sizes = [2_000, 40_000, 90_000, 200_000, 400_000, 900_000]
            data += bytes(max(0, sizes[turn] - len(data)))
            name = f"{number}-{turn}"
            open(f"{folder}/files/{name}", "wb").write(data)
            want[name] = [m.rule for m in rules.match(data=data)]
    # A hash is never asked for here: the pieces do not have one that matches.
    json.dump(want, open(folder + "/want.json", "w"))
    print(len(want), "files,", sum(map(len, want.values())), "matches")


main(sys.argv[1])
