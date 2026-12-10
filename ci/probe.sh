#!/usr/bin/env bash
C=~/.pub-cache/hosted/pub.dev
echo "== LOCK"; python3 - <<'P'
import re
s=open('pubspec.lock').read()
for m in re.finditer(r'\n  ([a-z_0-9]+):\n(?:    .*\n)*?    version: "([^"]+)"', s): print(m.group(1), m.group(2))
P
echo "== PlatformFile"; f=$(grep -rl "class PlatformFile" $C/file_picker_platform_interface-*/lib); echo $f; sed -n '/class PlatformFile/,/^}/p' $f | grep -vE "^\s*///" | head -70
echo "== FileType"; grep -rn "enum FileType" -A12 $C/file_picker_platform_interface-*/lib | head -14
echo "== XFile ctor"; grep -n "XFile(" -A8 $C/cross_file-*/lib/src/types/io.dart | head -14
