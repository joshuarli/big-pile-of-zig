let result: Result[List[Str]] = try { [f"{item}" for item in [true, false]] }
assert result? == ["true", "false"]
