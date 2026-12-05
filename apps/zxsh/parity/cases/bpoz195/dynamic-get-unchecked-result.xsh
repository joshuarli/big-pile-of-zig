let values: List[Any] = [1]
let table: Map[Str, Any] = {one: 1}
let found: Result[Any] = values.get(0)
let picked = table.get("one")
assert found is Ok(_)
assert picked is Ok(_)
