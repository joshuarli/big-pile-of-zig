type Port = Int range 1..=65535
type Byte = UInt range 0..256
type Server = {host: Str, port: Port}

pure listen(port: Port = 0) -> Port {
  port
}

pure fixed() -> Port {
  65536
}

let low: Port = 0
let byte: Byte = 256
let negative: Byte = -1
let ports: List[Port] = [80, 70000]
let maybe: Port? = 0
let server = Server(host: "a", port: 0)
let literal: Server = {host: "a", port: 65536}
var current: Port = 1
current = 0
print ${listen(0)} ${fixed()} $low $byte $negative ${ports.len()} ${maybe ?? 1} ${server.port} ${literal.port} $current
