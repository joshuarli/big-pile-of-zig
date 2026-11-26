let input = p"inputs/abc.bin"
let value = hash.md5(input)?.hex()
let line = f"md5 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
