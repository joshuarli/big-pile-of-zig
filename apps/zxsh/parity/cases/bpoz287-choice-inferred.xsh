type Rate = {value: Float?}
pure rate(sample: Rate?) -> Rate {
  let selected = if let current = sample { current } else { {value: null} }
  selected
}
assert rate(null).value == null
assert rate({value: 1.0}).value == 1.0
