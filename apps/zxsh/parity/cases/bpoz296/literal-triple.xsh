let strip = rx""":[^:
]*: """
print ${strip.replace("a: b: c\nd: e", with: "")}
let extended = rx"""(?x)
    ^ (a+) # repeated letters
    (b+) $
"""
print ${extended.matches("aabb")}
print ${json.encode(extended.captures("aab"))?}
print ${rx"""a"b""".matches("xa\"by")}
let multi = rx"""^x
y$"""
print ${multi.matches("x\ny")}
print ${multi.matches("xy")}
let token = rx"""#.*$|"(?:[^"\\]|\\.)*"|\$\{[^}]*\}|-{1,2}[A-Za-z][A-Za-z0-9-]*|&&|[|;<>&]"""
print ${json.encode(token.find("echo \"a\\\"b\" && ls -la | x # c"))?}
