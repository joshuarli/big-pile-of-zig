enum Choice { First(Int), Second, Third }
let item: Choice = .Second
if let First(value) = item {
  print ${value}
} else if let .Second = item {
  print second
} else {
  print third
}
