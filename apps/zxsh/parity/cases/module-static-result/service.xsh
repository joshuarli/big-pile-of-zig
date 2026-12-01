##! A fallible service.
## Echoes its argument.
export proc echo(value: Str) [] -> Result[Str, Error] { Ok(value) }
## Completes the request.
export proc done() [] -> Result[Unit, Error] { Ok() }
## Refuses a request.
export proc refuse() [error] -> Result[Unit, Error] { fail "bad" }
