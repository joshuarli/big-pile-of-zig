proc take(value: Any) -> Int { 1 }

test sample {
  var pending = []
  let count = take(pending)
  pending = pending.push("x")
  assert count == 1
  assert pending == ["x"]
}
