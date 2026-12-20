type Port = Int range 1..=65535

proc echo_port(port: Port) [error] -> Result[Str] {
  Ok(f"{port}")
}

let callee: Proc = echo_port
let result = callee.call(70000)
print ${result is Err(_)}
