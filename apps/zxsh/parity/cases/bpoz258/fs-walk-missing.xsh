# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:532-555: fs.walk fails before streaming when its root is missing.
for e in fs.walk(p"missing")? {
  print e.name
}
