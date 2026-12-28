p"module-data.xsh".write("""##! Aggregate module inputs for reference parity.
## A nonempty structural row with an extra field.
export let rows = [{names: ["cold"], count: 2, extra: "visible"}]
## A differently annotated empty list still has no mismatched element.
export const empty: List[Str] = []
## The actual value, not the optional declared type, matches Int.
export let present: Int? = 7
## A child-private record field.
export let private_row: Record = {private_spelling: "copied"}
""")
type Row = {count: Int?, names: List[Str]}
type Good = module {
  export let empty: List[Int]
  export let present: Int
  export let private_row: Record
  export let rows: List[Row]
  export optional let missing: List[Str]
}
type WrongRow = {count: Str}
type Wrong = module { export let rows: List[WrongRow] }
type Exact = exact module { export let rows: List[Row] }
let child = module.load(p"module-data.xsh")?
let checked = child.require(Good)?
assert checked.empty == []
assert checked.present == 7
assert checked.rows[0].names[0] == "cold"
assert checked.rows[0].count == 2
assert checked.private_row.get("private_spelling")? == "copied"
assert checked.get("missing") is Err(_)
match child.require(Wrong) {
  Ok(_) => assert false
  Err(error) => {
    assert error is MismatchedExport
    assert "found `export let rows: List`" in error.message, error.message
  }
}
match child.require(Exact) {
  Ok(_) => assert false
  Err(error) => {
    assert error is UnexpectedExport
    assert "unexpected export `private_row`: `export let private_row: Record`" in error.message, error.message
  }
}
let saved = checked.rows[0]
let erased = checked.private_row
p"module-data.xsh".write("""##! Aggregate module inputs for reference parity.
## A nonempty structural row with an extra field.
export let rows = [{names: ["warm"], count: 2, extra: "visible"}]
## A differently annotated empty list still has no mismatched element.
export const empty: List[Str] = []
## The actual value, not the optional declared type, matches Int.
export let present: Int? = 7
## A child-private record field.
export let private_row: Record = {private_spelling: "new"}
""")
let fresh = module.load(p"module-data.xsh")?.require(Good)?
assert fresh.rows[0].names[0] == "warm"
assert fresh.private_row.get("private_spelling")? == "new"
assert saved.names[0] == "cold"
assert erased.get("private_spelling")? == "copied"
assert checked.rows[0].names[0] == "cold"
print "closed-data"

