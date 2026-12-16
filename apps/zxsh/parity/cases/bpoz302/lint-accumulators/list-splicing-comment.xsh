let argv = ["head"] + (if true { # retain this explanation
  ["tail"]
} else { ["other"] })
print argv.len()
