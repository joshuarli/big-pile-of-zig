proc count_until(limit: Int) {
  var count = 0
  loop {
    count += 1
    if count > limit { return count }
    break when count > 10
  }
}
let _ = count_until(3)?
