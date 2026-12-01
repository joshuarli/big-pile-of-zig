proc one() [error] -> Result[Int] { defer { assert false }; 1 }
proc two() [error] -> Result[Int] { defer { assert false }; 2 }
let a = one()
let b = two()
let c = one()
let different = a == b
let same = a == c
print $different $same
