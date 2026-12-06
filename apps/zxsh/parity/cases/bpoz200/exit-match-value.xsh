proc stop(n: Int) -> Int {
 let selected = match n {
  0 => { exit 3 }
  else => 14
 }
 selected
}
print ${stop(1)}
print ${stop(0)}
