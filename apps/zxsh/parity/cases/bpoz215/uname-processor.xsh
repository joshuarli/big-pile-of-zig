let trailing_space = rx"[\x09-\x0d  ]+$"
print trailing_space.replace("unknown\n", with: "")
