let input = p"inputs/abc.bin"
let value = hash.checksum(input, "bsd")?.checksum
let line = f"bsd {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
