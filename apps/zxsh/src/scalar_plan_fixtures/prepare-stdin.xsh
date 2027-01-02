let a = bytes.from_ints([100 for _ in range(63)] + [21])?
let b = bytes.from_ints([98 for _ in range(2129)] + [97 for _ in range(1967)])?
assert a.len() == 64
assert b.len() == 4096
p"stdin-64.bin".write(a)?
p"stdin-4096.bin".write(b)?
