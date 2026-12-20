pure lookup(source: Map[Int]?) -> Result[Int]? {
  source?.get("a")
}
let data: Map[Int] = {["a"]: 7}
let missing: Map[Int] = {}
assert lookup(null) == null
let found = lookup(data)
assert found != null and found? == 7
let absent = lookup(missing)
assert absent != null and absent is Err(_)
proc choose(values: Result[List[Int], Error]) [error] -> Int {
  let ignored = values?[if true { return 1 } else { 0 }]
}
print choose(Ok([2]))
let missing_result: Result[List[Int], Error] = Err(error.failure("bad"))
assert try { choose(missing_result) } is Err(_)
