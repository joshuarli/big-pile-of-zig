let file = p"named-data.txt"
file.write(data: "hello")
print ${file.read_text()?}
