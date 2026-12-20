let result = try { [] |> range(0, 72057594037927936) }
assert result is Err(is HostIo)
if let Err(error) = result { assert error.errno == 12 }
let more = try { ["hello", "world"] |> repeat(36028797018963968) }
assert more is Err(is HostIo)
if let Err(error) = more { assert error.errno == 12 }
print "caught"
