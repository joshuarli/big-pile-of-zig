error LocalError = Bad(message: Str)
let data: Result[Int, LocalError] = Err(LocalError.Bad("inner"))
let outer = try {
  let inner = try { data? }
  print ${inner is Err(LocalError.Bad)}
  let again = try {
    let first = try { "4".parse_int()? }
    first? + 1
  }
  again?
}
print ${outer?}
let lifted = try { try { data? }? }
print ${lifted is Err(LocalError.Bad)}
let no = try { false }?
print $no
var n = 0
while true {
  n += 1
  let outer: Result[Unit] = try {
    defer { print f"outer {n}" }
    let inner: Result[Unit] = try {
      defer { print f"inner {n}" }
      continue when n < 2
      break
    }
  }
}
print $n
