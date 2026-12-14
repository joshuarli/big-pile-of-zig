proc invalid(flag: Bool) [] -> Int {
  let value = if flag { 4 } else { "bad" }
  value
}
print ${invalid(true)}
