error ReturnError = Failure : InvalidData
proc build() [error] -> Result[List[Str]] { let built = ["ok"]; built }
let result = build()?
assert result == ["ok"]
