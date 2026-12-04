pure ordered(container) {
  var visits = 0
  let result = try {
    let key = { visits += 1; -1 }
    key in { visits += 10; container }
  }
  {visits, result}
}
let signed: Map[Int, Int] = {[0]: 3}
let unsigned: Map[UInt, Int] = {[0]: 7}
let u = ordered(unsigned)
print ${u.visits}
match u.result { Ok(v) => print $v; Err(error) => print $error.message }
let s = ordered(signed)
print ${s.visits}
assert s.result == Ok(false)
