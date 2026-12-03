let file = p"write-mode-invalid.out"
file.write("before")
file.write("after", mode: 0o10000)
