proc main() [io] {
  let values = [3, 1, 2]
  let _ = values |> tee { |item| print f"tee:{item}" } |> collect()
  values |> each { |item| print f"each:{item}" }
  let rows = [{name: "beta", size: 2}, {name: "alpha", size: 1}]
  rows |> table.print
  rows |> table.print(columns: ["name", "size"])
}
