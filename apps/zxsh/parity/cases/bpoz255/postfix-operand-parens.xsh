let current = 0o754
let shift = 8
let bits = (current / shift).bit_and(7)
print $bits
print ${(current + 1).bit_or(2)}
print ${(current * 2).clear_bits(4)}
let negative = -12
print ${(-negative).bit_and(12)}
print ${(-shift).bit_or(1)}
let f = 2.5
match (-f).floor() {
  Ok(value) => print $value
  Err(failure) => print "no floor"
}
