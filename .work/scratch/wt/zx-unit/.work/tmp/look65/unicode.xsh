print ${rx"(?u)(?<!\w)é".find("aé é")[0].start}
print ${rx"(?u)(?<!\S)--prerelease\b".matches("\u{3000}--prerelease")}
print ${rx"(?u)\d".matches("४")}
