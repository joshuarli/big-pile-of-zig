let root = fs.open_root(p".")?
with held = root, inner = held.open_root(p".")? {
  assert inner.exists(p".")?
}
assert root.exists(p".") is Err(_)
print "ok"
