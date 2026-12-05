var rounds = 0
var total = 0
while rounds < 4 {
  rounds += 1
  let step: Result[Unit] = try {
    defer { print f"cleanup {rounds}" }
    continue when rounds == 2
    break when rounds == 4
    total += rounds
  }
}
print $rounds $total
let picked = try {
  let parsed = "7".parse_int()?
  var label = "none"
  if parsed > 5 { label = "big" } else { label = "small" }
  var count = 0
  while count < parsed { count += 3 }
  print $count
  match parsed {
    7 => { label = label + "-seven" }
    else => { label = label + "-other" }
  }
  label
}
print ${picked?}
let failed = try {
  let parsed = "x".parse_int()?
  print "unreachable"
  parsed
}
print ${failed is Err(_)}
