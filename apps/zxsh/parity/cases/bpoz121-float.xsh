let a: Float = 1.5
let b: Float = 2.0
print ${a + b}
print ${a - b}
print ${a * b}
print ${a / b}
print ${-0.0 == 0.0}
print ${a < b}
print ${1e-3}
print ${1.0 / 0.0}
print ${0.0 / 0.0}
print ${-0.0}
print ${0.0 / 0.0 == 0.0 / 0.0}
print ${0.0 / 0.0 <= 1.0}
print ${1e30}
print ${1e-20}
var n = 1.5
n += 0.5
n *= 2.0
print ${n}
let nan = 0.0 / 0.0
let xs = [nan]
print ${xs == xs}
