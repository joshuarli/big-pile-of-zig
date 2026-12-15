for x in [1.0, 0.5, 2.718281828459045, 100.0] {
  print "${x.ln()} ${x.exp()} ${x.sin()} ${x.cos()} ${x.tan()}"
}
let big = 1.0e12
let logarithm = big.ln()
print "${(logarithm / 3.0).exp().round() ?? 0}"
let zero = 0.0
let negative = -1.0
print "${zero.ln()} ${negative.ln()}"
pure wave(x: Float) -> Float { x.sin() + x.cos() }
print wave(0.5)
