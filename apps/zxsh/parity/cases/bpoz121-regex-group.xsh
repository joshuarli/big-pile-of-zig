print ${rx"^pre(cat|dog)post$".matches("predogpost")}
print ${rx"^pre(cat|dog)post$".matches("prebirdpost")}
print ${rx"^(猫|犬)$".matches("犬")}
print ${rx"^a(|bc)d$".matches("ad")}
print ${rx"^a(bc)d$".matches("abcd")}
