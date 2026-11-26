let input = p"inputs/abc.bin"
let value = hash.digest_file(input, "sm3")?.hex()
let line = f"sm3 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
