# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:229-235 and tests/fixtures/runtime/resource_producers.xsh:49-61: a try block captures a collected producer's failure as Result[List[T], Error], keeping a delegated typed payload and the child it owns.
error ChildError = Owned(child: ProcessHandle)
stream error_children() [process, error] -> Stream[Int] {
  let child = spawn run sleep 30 ?
  Err(ChildError.Owned(child:))?
}
stream delegated_errors() [process, error] -> Stream[Int] {
  yield @error_children()
}
stream fine() [] -> Stream[Int] { yield 1 }
let ok = try { fine() |> collect() }
print (ok is Ok(_))
let failed = try { delegated_errors() |> collect() }
match failed {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
let again = try { delegated_errors() |> collect() }
if let Err(ChildError.Owned {child: child}) = again {
  defer child.cancel(kill_after: 0ms)
  print (process.list()? |> any .pid == child.pid)
} else {
  print "no"
}
