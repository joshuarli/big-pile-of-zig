let values: Map[Path, Int] = {first: 1, [p"other"]: 2}
assert values.get(p"first")? == 1
assert values.get(p"other")? == 2
print "ok"
