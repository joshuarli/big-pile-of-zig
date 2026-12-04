let versions = {row.name: row.version for row in [{name: "pkg", version: "1"}, {name: "tool", version: "2"}]}
assert versions.get("tool")? == "2"
print "ok"
