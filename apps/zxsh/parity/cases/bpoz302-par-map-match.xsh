type Finding = {line: Int, text: Str}

proc read_source(src: Str) [error] -> Result[Str] {
  return Ok(src)
}

let findings = [" alpha\n beta "] |> par-map(jobs: 2) { |source|
  var hits: List[Finding] = []
  match read_source(source) {
    Ok(src) => {
      for item in src.lines() |> enumerate() {
        hits = hits.push({line: item.index + 1, text: item.value.trim()})
      }
    }
    Err(_) => {}
  }
  hits
}
assert findings == [[{line: 1, text: "alpha"}, {line: 2, text: "beta"}]]
