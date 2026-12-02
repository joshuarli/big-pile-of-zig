proc count_until(limit: Int) {
  var count = 0
  loop {
    count += 1
    while true { break }
    continue when count < 2
    if count > limit { return count }
  }
}
proc step_until(limit: Int) {
  var step = 0
  while true {
    step += 2
    if step > limit { return step }
  }
}
assert count_until(3)? == 4 and step_until(5)? == 6
