# On macOS linux.kill_all reads its signal before it reaches the platform: an
# unknown signal stops the script.
let _ = linux.kill_all(signal: "BOGUS")
print ("not reached")
