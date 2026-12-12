pure mhz(value: Float) -> Str {
  f"{(value / 1000.0).format(precision: 1)} GHz"
}
assert mhz(2500.0) == "2.5 GHz"

let value = 3100.0
assert (value / 1000.0).format(precision: 1) == "3.1"
