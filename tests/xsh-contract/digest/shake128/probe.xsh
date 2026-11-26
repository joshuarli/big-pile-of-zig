let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "shake128")?.hex()
let line = f"shake128 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
