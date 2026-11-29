print ${rx"^cat|dog$".matches("cats")}
print ${rx"^cat|dog$".matches("hotdog")}
print ${rx"a|b".matches("c")}
print ${rx"x|".matches("")}
print ${rx"[a|b]+".matches("|")}
print ${rx"a\|b".matches("a|b")}
