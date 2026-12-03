proc choose(ok: Bool) [] -> Int { let value: Result[Int] = try { assert ok, "missing"; 3 }; value ?? 7 }
print ${choose(true)} ${choose(false)}
