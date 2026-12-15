let xs = [1, 2]
xs == [1, 2]

proc check(n: Int) {
  match n {
    1 => n < 2,
    else => {},
  }
  n < 3
  print done
}
let _ = check(1)
