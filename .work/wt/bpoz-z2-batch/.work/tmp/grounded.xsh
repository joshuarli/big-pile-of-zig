pure first(value = second(3)) -> Int { value }
pure second(value: Int = first(4)) -> Int { value }
print ${first()} ${second()}
