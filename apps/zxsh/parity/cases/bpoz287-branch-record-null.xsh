type Rate = {value: Float?, valid: Bool}
type Row = {rate: Rate}

pure actual() -> Rate { {value: 2.0, valid: true} }

pure rows(missing: Bool) -> List[Row] {
  var result: List[Row] = []
  result += [{rate: if missing { {value: null, valid: false} } else { actual() }}]
  result
}

assert rows(true)[0].rate.value == null
assert rows(false)[0].rate.value == 2.0
