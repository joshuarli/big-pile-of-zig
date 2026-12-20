let flag = rx"(?u)(?<!\S)--prerelease\b"
pure test_key() { var baseline: Map[Str, Int] = {}; baseline["key"] = 1; baseline }
