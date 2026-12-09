let a1 = ["--version"]
print f"{a1 in [["--version"], ["-V"]]}"
let other = ["x"]
print f"{other in [["--version"], ["-V"]]}"
let nested = [["a"], ["b"]]
print f"{["b"] in nested}"
