print ${rx"^a{2}$".matches("aa")}
print ${rx"^a{2}$".matches("a")}
print ${rx"^é{1,3}$".matches("ééé")}
print ${rx"^é{1,3}$".matches("éééé")}
print ${rx"^x{2,}$".matches("xxxxx")}
print ${rx"^[a-c]{0,2}$".matches("")}
