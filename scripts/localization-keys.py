#!/usr/bin/env python3
"""Lists every text the apps look up, as the key the tables carry: one JSON array on stdout."""
import glob, json, re, sys

root = sys.argv[1] if len(sys.argv) > 1 else "."
call = re.compile(r'\bL(?:Key)?\("((?:[^"\\\n]|\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)|\\.)*)"\)')
hole = re.compile(r'\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)')
keys = []
for path in sorted(glob.glob(f"{root}/Sources/**/*.swift", recursive=True) + glob.glob(f"{root}/ios/App/**/*.swift", recursive=True)):
    for match in call.finditer(open(path, encoding="utf-8").read()):
        text = match.group(1)
        if hole.search(text):
            parts = hole.split(text)
            text = "%@".join(part.replace("%", "%%") for part in parts)
        text = text.replace("\\n", "\n").replace('\\"', '"')
        if text not in keys:
            keys.append(text)
json.dump(keys, sys.stdout, ensure_ascii=False, indent=1)
