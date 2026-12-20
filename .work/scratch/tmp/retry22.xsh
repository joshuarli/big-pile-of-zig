error FetchError = Busy(message: Str)
proc attempt() -> Result[Str, FetchError] { Err(FetchError.Busy(message: "busy")) }
let result = retry [] on (FetchError.Busy {..,}) { attempt()? }
