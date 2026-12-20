type Row = {name: Str}
let raw: Any = [{name: "a"}, {name: "b"}]
let rows: List[Map[Any]] = raw.require(List[Map[Any]])?
print (rows[1].get("name")?.require(Str)?)
assert raw.require(List[Row])?[0].name == "a"
let invalid: Any = json.decode("[{\"a\":1},{\"b\":\"wrong\"}]")?
match invalid.require(List[Map[Int]]) {
    Err(failure) => print $failure.message
    Ok(_) => assert false
}
let mixed = json.decode("[{\"a\":1},5]")?
match mixed.require(List[Map[Any]]) {
    Err(failure) => print $failure.message
    Ok(_) => assert false
}
