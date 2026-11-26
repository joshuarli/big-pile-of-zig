let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "shake256")?.hex()
let line = f"shake256 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
