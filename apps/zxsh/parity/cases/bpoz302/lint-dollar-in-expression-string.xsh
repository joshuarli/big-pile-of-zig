let body = "hello"
let line = "tags: $body"
let literal = "kept $HOME and \$body and $$body"
let raw = r"$body"
print $line $literal $raw
