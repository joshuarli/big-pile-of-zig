type Row = {value: Int}
type Holder = {payload: Result[Int, Str]}
let good: Any = [{value: 7}, {value: 8}]
let rows = good.require(List[Row])?
assert rows[0].value == 7
assert rows[1].value == 8
let stored: Record = {rows: [{value: 4}]}
let values = if "rows" in stored { stored.get("rows")?.require(List[Row])? } else { [] }
assert values[0].value == 4
let missing: Record = {}
let empty = if "rows" in missing { missing.get("rows")?.require(List[Row])? } else { [] }
assert empty == []
let reversed = if true { [] } else { [{value: 4}] }
assert reversed == []
pure reversed_tail() { if true { [] } else { [4] } }
assert reversed_tail() == []
pure present(value: Int?) {
  if let found = value { [found] } else { [] }
}
assert present(3) == [3]
assert present(null) == []
let failure: Result[Int, Str] = Err("opaque")
let hidden: List[Record] = [{payload: failure}]
let box: Any = hidden
let copy = box.require(List[Record])?
assert copy == hidden
let recovered = copy[0].get("payload")?
assert recovered == failure
let typed: Holder = {payload: failure}
let erased: Record = typed
let restored = erased.require(Holder)?
assert restored.payload == typed.payload
print "ok"
