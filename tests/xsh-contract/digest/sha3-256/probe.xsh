let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "sha3", length: 256)?.hex()
let line = f"sha3-256 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
