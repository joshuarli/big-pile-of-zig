type Row = {name: Str}
let raw: Any = [{name: "a"}, {name: "b"}]
let rows: List[Map[Any]] = raw.require(List[Map[Any]])?
assert rows[1].get("name")?.require(Str)? == "b"
assert raw.require(List[Row])?[0].name == "a"
let invalid: List[Any] = [{a: 1}, {b: "wrong"}]
match invalid.require(List[Map[Int]]) {
    Err(failure) => assert failure.message == "schema check failed at $[1][\"b\"]: expected Int, found Str"
    Ok(_) => assert false
}
let mixed: List[Any] = [{a: 1}, 5]
match mixed.require(List[Map[Any]]) {
    Err(failure) => assert failure.message == "schema check failed at $[1]: expected Map, found Int"
    Ok(_) => assert false
}
