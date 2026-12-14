type Sample = {current: Int?, voltage: Int?, label: Str}

pure power(sample: Sample) -> Int? {
  if sample.current != null and sample.voltage != null {
    let {current: amps, voltage, ..} = sample
    amps * voltage
  } else {
    null
  }
}

assert power({current: 3, voltage: 8, label: "live"}) == 24
assert power({current: null, voltage: 8, label: "off"}) == null
