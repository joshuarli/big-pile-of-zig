let input = p"inputs/abc.bin"
let value = hash.crc32c(b"abc")
let line = f"crc32c {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
