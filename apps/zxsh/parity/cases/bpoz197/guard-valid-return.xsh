pure select(raw: Str?) -> Str { return "missing" when raw == null; raw }
print ${select("present")}
