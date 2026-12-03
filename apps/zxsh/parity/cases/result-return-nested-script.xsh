type StringListResult = Result[List[Str]]
proc build_explicitly() [error] -> Result[List[Str]] { return Ok(["ok"]) }
proc build_through_alias() [error] -> StringListResult { return Ok(["ok"]) }
proc leaf(value: Int) [error] -> Result[Int] { return Ok(value) }
proc middle(value: Int) [error] -> Result[Int] { leaf(value)? }
let direct = build_explicitly()?
let alias = build_through_alias()?
assert direct[0] == "ok"
assert alias[0] == "ok"
assert middle(3)? == 3
