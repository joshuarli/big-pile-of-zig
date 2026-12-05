stream values() [] -> Stream[Int] { yield 1; yield 2 }
pure collect_values(source) { source |> collect }
pure text_source() -> Result[List[Str], Str] { Ok(["a", "b"]) }
assert collect_values([1, 2]) == [1, 2]
assert collect_values(set.from([2, 1])) == [1, 2]
assert collect_values(values()) == [1, 2]
assert collect_values(text_source()) == ["a", "b"]
pure collect_list(source: List[Int]) -> List[Int] { source |> collect }
pure collect_set(source: Set[Int]) -> List[Int] { source |> collect }
assert collect_list([3]) == [3]
assert collect_set(set.from([2, 1])) == [1, 2]
print "domains preserved"
