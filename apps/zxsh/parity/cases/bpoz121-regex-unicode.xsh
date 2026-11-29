print ${rx"^.$".matches("é")}
print ${rx"^.$".matches("\n")}
print ${rx"^é+$".matches("éé")}
print ${rx"^a\.b$".matches("a.b")}
print ${rx"^a\.b$".matches("axb")}
print ${rx"^a\nb$".matches("a\nb")}
