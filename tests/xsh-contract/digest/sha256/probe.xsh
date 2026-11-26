let input = p"inputs/abc.bin"
let value = hash.sha256(input)?.hex()
let line = f"sha256 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
