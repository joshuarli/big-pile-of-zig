proc check() [io] {
  let items = range(5, 2)
  let alias = items
  print (items.collect().len())
  print (alias.collect().len())
  let empty = range(0)
  print (empty.collect().len())
}
check()
