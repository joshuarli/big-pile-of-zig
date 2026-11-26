let input = p"inputs/abc.bin"
let value = hash.checksum(input, "crc")?.checksum
let line = f"crc {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
