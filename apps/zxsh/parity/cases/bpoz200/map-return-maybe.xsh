pure f(values: List[Int]) -> Int {
 let _ = values |> map { |n| if true { return n }; n } |> collect()
}
print ${f([17])}
