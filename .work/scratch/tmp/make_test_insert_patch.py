#!/usr/bin/env python3
import sys

path = "apps/zxsh/src/tests.zig"
name = sys.argv[1]
lines = open(path).read().splitlines()
start = lines.index(f'test "{name}" {{')
end = next(index for index in range(start + 1, len(lines)) if lines[index].startswith('test "'))
block = lines[start:end]
anchor = lines.index('test "lint and fmt keep only required conversion parentheses" {')
after = lines[anchor:anchor + 3]
if len(after) != 3:
    raise SystemExit("bad insertion anchor")
old_count = 5
new_count = old_count + len(block)
print(f"diff --git a/{path} b/{path}")
print(f"--- a/{path}")
print(f"+++ b/{path}")
print(f"@@ -12085,{old_count} +12085,{new_count} @@")
print(" }")
print(" ")
for line in block:
    print("+" + line)
for line in after:
    print(" " + line)
