let single = rx"^a.b$"
print ${single.matches("aéb")}
print ${single.matches("aéeb")}
print ${single.matches("a\nb")}
print ${rx"([.])(\.)".matches("x..")}
print ${rx"([.])(\.)".matches("x.x")}
