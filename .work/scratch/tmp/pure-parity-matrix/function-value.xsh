pure f() -> Int { 1 }
pure apply(f: Pure) -> Int { f.call() }
print ${apply(f)}
