let r = "a\u{2028}b c".fields()
print ${r.len()} ${r.join(separator: "|")}
