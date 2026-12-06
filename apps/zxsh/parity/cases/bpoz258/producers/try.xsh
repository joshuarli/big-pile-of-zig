# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:229-235: a try block collects a module-qualified producer and keeps the child its typed failure owns.
use producers
let failed = try { producers.delegated_errors() |> collect() }
if let Err(producers.ChildError.Owned {child: child}) = failed {
  defer child.cancel(kill_after: 0ms)
  print (process.list()? |> any .pid == child.pid)
} else {
  print "no failure"
}
