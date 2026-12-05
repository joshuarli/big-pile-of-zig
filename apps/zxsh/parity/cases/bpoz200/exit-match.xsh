proc stop(n: Int) {
 match n {
  0 => exit 0
  else => exit if true { 42 } else { 1 }
 }
}
stop(1)
