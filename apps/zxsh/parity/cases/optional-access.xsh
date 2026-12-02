type Row = {label: Str?, count: Int}
let present: Row? = Row(label: "ready", count: 7)
let absent: Row? = null
let not_labeled: Row? = Row(label: null, count: 3)
let values: List[Int]? = [11]
let missing: List[Int]? = null
assert (present?.label ?? "none") == "ready"
assert (present?.count ?? 0) == 7
assert (absent?.label ?? "none") == "none"
assert (not_labeled?.label ?? "none") == "none"
assert (values?[0] ?? 0) == 11
assert (missing?[1 / 0] ?? 0) == 0
proc produced() [error] -> Result[Row] { return Row(label: "result", count: 9) }
assert produced()?.count == 9
print "guarded access matched"
