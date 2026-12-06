type R = {exit_code: Int}
type O = {timeout_ms: Int}
error E = Busy(code: Int) | Other
proc f(n: Int, o: O) -> Result[R, E] {
  if n == 1 { return Err(.Busy(code: 1)) }
  Ok({exit_code: n + o.timeout_ms})
}
let codes = [0, 1, 2] |> par-map(jobs: 2) { |index|
  let command = f"exit {index}"
  match f(index, {timeout_ms: 5000}) {
    Ok(result) => result.exit_code,
    Err(.Busy {..}) => 0,
    Err(_) => -1,
  }
}
print ${codes[0]} ${codes[1]} ${codes[2]}
