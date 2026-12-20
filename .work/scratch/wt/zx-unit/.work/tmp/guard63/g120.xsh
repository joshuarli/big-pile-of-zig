proc f() -> Int { return 1 when false; return 2 unless false; 3 }
print ${f()}
