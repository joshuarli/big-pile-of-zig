pure any_value(x) -> Int { let y: Any = x; 1 }
pure union_value(x) { let y: Union[Int, Str] = x; y }
pure list_value(x) { let y: List[Int] = x; y }
assert any_value(42) == 1
let union_item = union_value(4)
assert union_item is Int
assert list_value([1, 2]) == [1, 2]
