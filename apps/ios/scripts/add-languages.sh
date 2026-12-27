#!/bin/bash
# Run by XcodeGen after generating (project.yml, postGenCommand), in the folder of the project:
# adds languages to the project's list so Xcode offers them in the String Catalog.
set -euo pipefail
LANGUAGES="zh-Hant de es fr it ja ko pt-BR pt-PT"   # besides en and zh-Hans, which are translated
python3 - MirrorSoul.xcodeproj/project.pbxproj $LANGUAGES <<'PY'
import re, sys
path, languages = sys.argv[1], sys.argv[2:]
text = open(path).read()
head, listed, tail = re.search(r"(knownRegions = \(\n)(.*?)(\t*\);)", text, re.S).groups()
have = [line.strip(' \t,"') for line in listed.splitlines()]
extra = "".join('\t\t\t\t%s,\n' % ('"%s"' % code if "-" in code else code) for code in languages if code not in have)
open(path, "w").write(text.replace(head + listed + tail, head + listed + extra + tail, 1))
PY
