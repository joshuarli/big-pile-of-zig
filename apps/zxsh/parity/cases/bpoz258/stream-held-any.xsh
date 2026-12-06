# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/runtime-type-contracts.xsh:40-63: a producer call held in Any is a lazy stream: type tests and a dynamic call that only receives it do not pull it.
stream values(marker: Path) [fs, error] -> Stream[Int] {
  marker.write("pulled")
  yield 7
}
proc hold(value: Stream[Int]) [] -> Int { 1 }
proc inner(marker: Path) [fs, error] -> Bool {
  let held: Any = values(marker)
  held is Stream[Int]
}
let dir = fs.tempdir()?
let base = dir.host_path()?
let marker = fp"{base}/pulled"
let held: Any = values(marker)
print (held is Stream[Int])
print (held is Stream[Str])
print (held is Int)
let callable: Proc = hold
print (callable.call(held)?.require(Int)?)
print inner(marker)
print marker.exists()?
