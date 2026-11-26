let input = p"inputs/abc.bin"
let value = hash.checksum(input, "crc32b")?.checksum
let line = f"crc32b {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
