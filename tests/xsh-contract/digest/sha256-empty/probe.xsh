let input = p"inputs/empty.bin"
let value = hash.sha256(input)?.hex()
let line = f"sha256-empty {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
