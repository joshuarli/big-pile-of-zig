# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:185-199: module-qualified producers in a list keep the children and roots they emit after a full collect or a bounded take.
use producers
for source in [producers.children(), producers.delegated_children(), producers.listed_children()] {
  let children = source |> collect()
  for child in children {
    defer child.cancel(kill_after: 0ms)
    print (process.list()? |> any .pid == child.pid)
  }
}
for source in [producers.roots(), producers.delegated_roots()] {
  let roots = source |> take(1)
  print roots.len()
  for root in roots {
    defer root.close()
    print root.exists(p".")?
  }
}
