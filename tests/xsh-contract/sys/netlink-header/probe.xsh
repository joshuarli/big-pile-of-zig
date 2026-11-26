let packet = p"inputs/packet.bin".read_bytes()?
print f"{bytes.unpack_le(packet, 4, 0)?} {bytes.unpack_le(packet, 2, 4)?} {bytes.unpack_le(packet, 2, 6)?} {bytes.unpack_le(packet, 4, 8)?} {bytes.unpack_le(packet, 4, 12)?}"
var parts: List[Str] = []
for index in range(16, packet.len()) { parts = parts + [f"{packet.byte_at(index) ?? -1}"] }
print parts.join(",")
