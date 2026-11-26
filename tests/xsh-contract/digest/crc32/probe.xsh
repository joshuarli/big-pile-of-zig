let input = p"inputs/abc.bin"
let value = hash.crc32(b"abc")
let line = f"crc32 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
