let loaded: Result[Str] = Ok("#!/bin/sh\n")
let shebang = match loaded {
  Ok(text_value) => (text_value.split("\n").get(0) ?? "")
  Err(_) => ""
}
