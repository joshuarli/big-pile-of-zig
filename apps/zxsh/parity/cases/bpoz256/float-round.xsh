for v in [0.5, 1.5, 2.5, -0.5, -1.5, -2.5, 1234.5678, 0.0, -0.0, 0.49999999999999994, 4503599627370497.0, 9.2e18, -9.2e18] {
  let r = v.round()
  print f"{v} -> {r ?? -1}"
}
let big = 1.0e19
match big.round() {
  Ok(n) => print f"ok {n}"
  Err(failure) => print f"failed: {failure.message}"
}
let nan = "nan".parse_float()?
match nan.round() {
  Ok(n) => print f"ok {n}"
  Err(failure) => print f"failed: {failure.message}"
}
let half = 2.5
let rounded = half.round()?
print ${rounded + 1}
let scaled = (half * 1000.0).round() ?? 0
print $scaled
let failed = big.round()?
