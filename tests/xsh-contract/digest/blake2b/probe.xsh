let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "blake2b")?.hex()
let line = f"blake2b {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
