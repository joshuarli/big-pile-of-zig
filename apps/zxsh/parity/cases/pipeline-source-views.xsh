pure collect_values(values: Result[List[Result[Int, Str]]]) -> List[Result[Int, Str]] { values |> collect }
pure collect_nested(values: Result[Result[List[Int]]]) -> Result[List[Int]] { values? |> collect }
stream source_values() [] -> Stream[Int] { yield 1; yield 2 }
proc collect_nested_stream(values: Result[Result[Stream[Int]]]) [error] -> Result[List[Int]] { values? |> collect }
let values: Result[List[Result[Int, Str]]] = Ok([Err("opaque")])
let observed = collect_values(values)
assert match observed[0] { Ok(_) => false, Err(message) => message == "opaque" }
let nested: Result[Result[List[Int]]] = Ok(Ok([1, 2]))
assert collect_nested(nested)? == [1, 2]
let nested_stream: Result[Result[Stream[Int]]] = Ok(Ok(source_values()))
assert collect_nested_stream(nested_stream)? == [1, 2]
print "views preserved"
