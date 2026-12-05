var spins = 0
let result = within 50ms {
  while spins >= 0 { spins += 1 }
  spins
}
assert spins > 0
print (result is Err(_))
