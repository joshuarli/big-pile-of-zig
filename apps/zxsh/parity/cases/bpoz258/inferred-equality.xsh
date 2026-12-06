# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:557-566: `==` and `!=` on an item of an empty list local whose type a later append settles.
proc main() [process, error] -> Unit {
  var worker_pids = []
  defer {
    for pid in worker_pids {
      let child_is_live = process.list()? |> any { |entry|
        entry.pid == pid and entry.status != "Z"
      }
      print $child_is_live
      if child_is_live {
        let _ = process.kill(pid, signal: "KILL")
      }
    }
  }
  var names = []
  for name in names {
    let same = "x" == name or name != "y"
    print $same
  }
  names += ["x"]
  for name in names {
    let same = "x" == name and name != "y"
    print $same
  }
  let child = spawn run sleep 30 ?
  worker_pids += [child.pid]
  child.cancel(kill_after: 0ms)?
  print "done"
}
main()
