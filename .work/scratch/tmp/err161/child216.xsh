##! A module.
type Row = {v: Int, extra: Str}
## Return.
export pure row() -> Result[Row, Error] { Ok({v: 2, extra: "abc"}) }
## Read.
export pure read(r: Row) -> Int { r.v }
