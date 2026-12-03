let a = set.from([p"/a//b", p"/a/b"])
assert a == set.from([p"/a/b"])
assert p"/a//b" in a
