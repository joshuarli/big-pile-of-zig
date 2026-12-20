var baseline: Map[Str, Int] = {}
baseline["hello"] = (baseline.get("hello") ?? 0) + 1
print baseline["hello"]
