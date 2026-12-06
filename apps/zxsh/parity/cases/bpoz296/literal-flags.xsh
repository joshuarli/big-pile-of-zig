let ci = rx"(?i)^\s*[a-z_]+=([0-9]+)$"
print ${ci.matches("  SIZE=42")}
print ${json.encode(ci.captures("Size=7"))?}
print ${rx"(?m)^b+".matches("a\nbb")}
print ${rx"^b+".matches("a\nbb")}
print ${rx"(?s)a.b".matches("a\nb")}
print ${rx"a.b".matches("a\nb")}
print ${json.encode(rx"(?m)^(err|warn)\[".captures("ok\nwarn[x]"))?}
print ${rx"(?i:ab)c".matches("ABc")}
print ${rx"(?i:ab)c".matches("ABC")}
print ${rx"(?ms)^x.y$".matches("q\nx\ny\nz")}
print ${rx"(?i)(?-i)a".matches("A")}
print ${rx"(?U)a+".replace("aaa", with: "b")}
print ${rx"(?x) a b # comment".matches("ab")}
print ${rx"(?s)test-1\n.*test-2\n".matches("test-1\nx\ny\ntest-2\n")}
print ${json.encode(rx"(?s)^(.*)tail [0-9]+\n$".captures("a\nb\ntail 12\n"))?}
print ${rx"(?m)^\^ .*\n".replace("x\n^ y\nz\n", with: "")}
print ${rx"(?R)^a$".matches("a\r\nb")}
