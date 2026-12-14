type Row = {name: Str, size: Int}
stream values() [] -> Stream[Int] { yield 3; yield 1; yield 2 }
stream rows() [] -> Stream[Row] {
  yield {name: "beta", size: 2}
  yield {name: "alpha", size: 1}
}
proc main() [io] {
  let _ = values() |> tee { |item| print f"tee:{item}" } |> collect()
  values() |> each { |item| print f"each:{item}" }
  rows() |> table.print
  rows() |> table.print(columns: ["name", "size"])
}
