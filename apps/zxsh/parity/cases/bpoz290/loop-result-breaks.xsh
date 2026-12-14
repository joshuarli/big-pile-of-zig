error FetchError = Busy(message: Str) | Fatal(message: Str)
proc attempt() -> Result[Str, FetchError] { Err(FetchError.Busy(message: "busy")) }
var attempts = 0
let result = loop {
  attempts += 1
  let next = attempt()
  match next {
    Ok(value) => break Ok(value)
    Err(reason) => {
      break Err(reason) unless reason is FetchError.Busy
      break Err(reason) when attempts == 2
    }
  }
}
print ${attempts} ${result is Err(_)}
