const pattern = rx"^static$"
print ${pattern.matches("static")}
print ${pattern.matches("statics")}
print ${rx"^[a-z]+$".matches("abc")}
print ${rx"^[a-z]+$".matches("a2")}
