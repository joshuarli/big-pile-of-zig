# Origin: BPOZ-258, XSH 2c92eebef src/runtime/eval/lowered_run/indexed_run/producer.rs:166-180: a producer may yield an Int-field record as its UInt-field item type when the value fits.
type Row = {name: Str, count: UInt}
stream rows(count: Int) -> Stream[Row] {
  let row = {name: "a", count: count}
  yield row
  yield {name: "b", count: count + 1}
}
let got = rows(3) |> collect()
print got.len()
print got[1].count
