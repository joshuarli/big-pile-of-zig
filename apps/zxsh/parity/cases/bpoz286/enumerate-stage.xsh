let xs = ["a", "b"]
for item in xs |> enumerate() {
  print ${item.index} ${item.value}
}
let ys = xs |> enumerate |> collect()
print ${ys.len()} ${ys[1].index}
stream vals() -> Stream[Int] { yield 5; yield 6 }
proc main() {
  let e = vals() |> enumerate |> collect()
  print ${e[1].index} ${e[1].value}
}
main()
