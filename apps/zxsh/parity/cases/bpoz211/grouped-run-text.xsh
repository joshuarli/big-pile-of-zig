let input = p"payload.txt"
input.write("grouped\n")
let output = run.text (
  "/bin/cat"
  < $input
)
print output.trim()
