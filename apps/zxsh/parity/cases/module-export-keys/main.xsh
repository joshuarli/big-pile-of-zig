use members
assert "zeta" in members.keys()
assert "hidden" not in members.keys(), "private binding"
for name in members.keys() { print $name }
