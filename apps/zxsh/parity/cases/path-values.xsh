let root = p"a//b"
let child = fp"{root}/c"
assert child == p"a//b/c"
print $child
print f"{root}"
