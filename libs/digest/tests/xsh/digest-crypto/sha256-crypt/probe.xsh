let password = p"inputs/password.txt".read_text()?.trim()
let stored = p"inputs/hash.txt".read_text()?.trim()
let ok = applet.verify_password(password, stored)
let line = f"sha256-crypt {ok}"
p"effects/crypto.txt".write(f"{line}\n")
print $line
