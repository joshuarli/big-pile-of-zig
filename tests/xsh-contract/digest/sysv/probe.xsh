let input = p"inputs/abc.bin"
let value = hash.checksum(input, "sysv")?.checksum
let line = f"sysv {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
