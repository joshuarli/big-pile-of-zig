run /usr/bin/printf %s "before\n" > first
let result = spawn run /bin/echo unreachable 2> first < missing-input
test.error_kind(result, "redirection")
let text = p"first".read_text()?
print (text.byte_len())
