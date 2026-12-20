let x = try { range(9223372036854775807).collect() }
assert x is Err(is HostIo)
if let Err(error) = x { assert error.errno == 12 }
