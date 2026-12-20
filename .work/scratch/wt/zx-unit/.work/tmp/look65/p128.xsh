let parsed = regex.compile(r"(?i:(?=a))a")
if let Ok(re) = parsed { print ${re.matches("A")} ${re.matches("aab")} ${re.matches("éx")} } else { print rejected }
