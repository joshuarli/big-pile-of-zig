type D = {a: Int?, b: Str, c: Str?}
pure f(rows: List[D]) -> List[D] {
  var out: List[D] = []
  for row in rows {
    out += [{...row, a: null, b: "x"}]
  }
  out
}
pure g(row: D) -> D {
  {...row, a: null}
}
pure h(rows: List[D]) -> List[D] {
  var out: List[D] = [{...row, c: null} for row in rows]
  out
}
let rows = f([{a: 1, b: "q", c: "z"}])
print ${rows[0].a ?? 0} ${rows[0].b} ${rows[0].c ?? "none"}
print ${g({a: 1, b: "q", c: "z"}).a ?? 0}
print ${h(rows)[0].c ?? "none"}
