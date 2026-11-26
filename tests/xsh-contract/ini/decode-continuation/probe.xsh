let config = ini.decode("""Global: root
[server]
Host = example.test
message = hello
  world
""")?
print json.encode(config)?
let encoded = ini.encode({Global: config.Global, server: {Host: json.get(config, ["server", "Host"])?, message: json.get(config, ["server", "message"])?}})?
print $encoded
print json.encode(ini.decode(encoded)?)?
