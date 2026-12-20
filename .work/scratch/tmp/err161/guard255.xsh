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
