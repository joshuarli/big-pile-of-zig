let s = "a,b,c,d"
print ${s.split(",", 0).len()}
print ${s.split(",", -1).len()}
print ${s.split("").len()}
