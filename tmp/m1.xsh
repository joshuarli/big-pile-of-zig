pure known_in_list(items, known: List[Str]) {
  var count = 0
  for item in items { if item in known { count += 1 } }
  count
}
let rejected = known_in_list([1, 2], ["a"])
