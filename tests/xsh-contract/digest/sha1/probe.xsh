let input = p"inputs/abc.bin"
let value = hash.sha1(input)?.hex()
let line = f"sha1 {value}"
p"effects/digest.txt".write(f"{line}\n")
print $line
