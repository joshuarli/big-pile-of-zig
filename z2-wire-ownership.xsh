enum State: Str { Ready = "ready" }
type Row = {items: Map[List[State?]]}
type RawItems = {a: List[Str?]}
type Raw = {items: RawItems}
let raw = json.decode("{\"items\":{\"a\":[\"ready\",null]}}")?
let row = raw.require(Row)?
let states = row.items.get("a")?
assert states[0] == Ready
assert states[1] == null
assert raw.require(Raw)?.items.a[0] == "ready"
let invalid = json.decode("{\"items\":{\"a\":[\"ready\"],\"z\":[\"invalid\"]}}")?
match invalid.require(Row) {
    Err(failure) => assert failure.message == "schema check failed at items[\"z\"][0]: unknown wire string \"invalid\" for State"
    Ok(_) => assert false
}
assert invalid.require(Raw)?.items.a[0] == "ready"
