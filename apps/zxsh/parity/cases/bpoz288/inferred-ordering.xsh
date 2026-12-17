pure count_previous(values: List[Int], limit: Int) -> Int {
  var end = null
  var count = 0
  let seen = collect {
    for value in values {
      if end != null {
        let previous = end
        if value > previous and value >= previous { count += 1 }
      }
      end = value
      yield value
    }
  }
  let kept = seen.len()
  if end != null and end > limit { return count + kept }
  count
}

pure early_guard(values: List[Int]) -> Bool {
  var end = null
  if end != null {
    let previous = end
    if values.len() >= previous { return true }
  }
  end = 3
  false
}

assert count_previous([1, 3, 2], 4) == 1
assert !early_guard([1, 2])
print "ok"
