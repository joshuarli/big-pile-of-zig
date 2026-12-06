for v in [0.0, -0.0, 1.0, 0.125, 0.375, 2.675, 1.005, 123456.789, -3.14159, 1e21, 1e-7, 9.995, 0.5, 1.5, 2.5] {
  print f"{v.format()}|{v.format(0)}|{v.format(1)}|{v.format(2)}|{v.format(precision: 3)}"
}
let third = 1.0 / 3.0
print f"{third.format(100)}"
let nan = "nan".parse_float()?
let inf = "inf".parse_float()?
let ninf = "-inf".parse_float()?
print f"{nan.format(2)} {inf.format(0)} {ninf.format()}"
let two = 2.0
let text: Str = two.format(1)
print $text
let x = 1.5
print f"{x.format(101)}"
print "unreached"
