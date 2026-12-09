# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:298: a producer yields the propagated value of a fallible method, and a failure ends the consumer with the producer's error.
stream root_exists(root: FsRoot) [fs, error] -> Stream[Bool] {
  yield root.exists(p".")?
  yield root.exists(p"missing")?
}
stream texts(root: FsRoot) [fs, error] -> Stream[Str] {
  yield root.read_text(p"absent")?
}
let root = fs.tempdir()?
let two = root_exists(root) |> collect()
print two.len()
print two[0]
print two[1]
let rows = texts(root) |> collect()
print "unreached"
