stream values() [] -> Stream[Int] { yield 1; yield 2 }
pure collect_values(source) { source |> collect }
pure text_source() -> Result[List[Str], Str] { Ok(["a", "b"]) }
assert collect_values([1, 2]) == [1, 2]
assert collect_values(set.from([2, 1])) == [1, 2]
assert collect_values(values()) == [1, 2]
assert collect_values(text_source()) == ["a", "b"]
let wrapped: Result[Stream[Int]] = Ok(values())
assert collect_values(wrapped) == [1, 2]
print "domains preserved"
