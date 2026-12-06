# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:214-228: a producer splicing a list of Int-field records into a UInt-field item type fails at the list, after running its defers.
type ChildRow = {child: ProcessHandle, count: UInt}
stream rows(count: Int) [process, error] -> Stream[ChildRow] {
  let child = spawn run sleep 30 ?
  defer {
    let live = process.list()? |> any .pid == child.pid
    print $live
  }
  let row = {child: child, count: count}
  yield @[row]
}
let kept = rows(1) |> collect()
print kept[0].count
kept[0].child.cancel(kill_after: 0ms)?
let _ = rows(-1) |> collect()
