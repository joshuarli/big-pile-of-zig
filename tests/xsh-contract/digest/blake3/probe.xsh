let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "blake3")?.hex()
let line = f"blake3 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
