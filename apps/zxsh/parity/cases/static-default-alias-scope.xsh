let value = 5
proc choose(value = value) -> Int { value }
proc other(value = 10) -> Int { value }
proc caller(value: Int) -> Int {
  let choose = other
  let alias = choose
  alias() + choose.call(value: value)
}
print ${caller(3)}
