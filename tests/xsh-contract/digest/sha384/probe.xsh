let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "sha384")?.hex()
let line = f"sha384 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
