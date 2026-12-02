let relative: RelPath = p"./a/./b"
let absolute: Path = p"/a/b"
let normalized: RelPath = relative.normalize()
assert normalized == p"a/b"
assert relative != absolute
assert relative.parent().display() == "./a"
print normalized.display()
