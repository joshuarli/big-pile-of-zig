let input = p"inputs/abc.bin"
let value = hash.sha512(input)?.hex()
let line = f"sha512 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
