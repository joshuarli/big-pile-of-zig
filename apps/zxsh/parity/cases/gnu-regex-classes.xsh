let utf = rx"^[^\x00-\x1f\x7f-\x9f']*$"
print ${utf.matches("é")}
print ${utf.matches("\u{7f}")}
print ${utf.matches("\u{80}")}
print ${utf.matches("\u{9f}")}
print ${utf.matches("\u{a0}")}
print ${utf.matches("\n")}
print ${utf.matches("'")}
let ascii = rx"^[\x20-\x26\x28-\x7e]*$"
print ${ascii.matches("abc~")}
print ${ascii.matches("'")}
print ${ascii.matches("é")}
let special = rx"[&*()|\[;<>?! `$\\^=]"
print ${special.matches("[")}
print ${special.matches("\\")}
print ${special.matches("&")}
print ${special.matches("z")}
let name = rx"^[A-Za-z0-9_.,+%@:/{}\]-][A-Za-z0-9_.,+%@:/{}\]~#-]*$"
print ${name.matches("a-~#]")}
print ${name.matches("~a")}
print ${name.matches("-a")}
print ${rx"^[α-ω\n-\r]+$".matches("β\t")}
print ${rx"^[α-ω\n-\r]+$".matches("β\n")}
