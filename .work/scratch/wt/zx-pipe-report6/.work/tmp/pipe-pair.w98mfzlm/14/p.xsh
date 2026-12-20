let cmd = ["sh", "-c", "exit 6"]
run @cmd | run cat > result
