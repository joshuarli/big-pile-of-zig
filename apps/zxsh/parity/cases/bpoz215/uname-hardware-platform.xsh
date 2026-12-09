let trailing_space = rx"[   - ]+$"
print trailing_space.replace("unknown  ", with: "")
