let datagram = p"inputs/ack.bin".read_bytes()?
let code = bytes.unpack_le(datagram, 4, 16)?
let kind = bytes.unpack_le(datagram, 2, 24)?
let flags = bytes.unpack_le(datagram, 2, 26)?
let seq = bytes.unpack_le(datagram, 4, 28)?
let port = bytes.unpack_le(datagram, 4, 32)?
print f"{code} {kind} {flags} {seq} {port}"
