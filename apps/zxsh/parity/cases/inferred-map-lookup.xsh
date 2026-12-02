pure lookup(environment, key) -> Bytes {
  let value = environment.get(key) ?? b""
  bytes.concat([bytes.from_text(key), b"=", value])
}
let environment: Map[Str, Bytes] = {HOME: b"/root"}
assert lookup(environment, "HOME") == b"HOME=/root"
assert lookup(environment, "PATH") == b"PATH="
