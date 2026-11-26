let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "sha224")?.hex()
let line = f"sha224 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
