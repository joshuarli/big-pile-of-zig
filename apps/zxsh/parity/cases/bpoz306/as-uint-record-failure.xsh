type Endpoint = {host: Str, port: UInt}

pure endpoint(spec: Str) -> Result[Endpoint] {
  let fields = spec.split(":")
  Ok({host: fields[0], port: fields[1] as UInt})
}

let ok = endpoint("localhost:8080")?
print f"{ok.host} {ok.port}"
let bad = endpoint("localhost:http")
print "built"
print f"{bad?.port}"
