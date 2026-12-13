type Options = {from: Bytes?, count: Int?}

proc options(early: Bool) -> Result[Options] {
  var from = null
  var count = null
  return {from: from, count: count} when early
  from = b"x"
  count = 7
  {from: from, count: count}
}

let early = options(true)?
assert early.from == null
assert early.count == null
let late = options(false)?
assert late.from == b"x"
assert late.count == 7
