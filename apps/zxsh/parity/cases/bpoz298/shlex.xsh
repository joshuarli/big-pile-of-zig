for word in ["", "plain", "a=b", "it's", "two words", "tab\there", "é", "x\ny", "--flag=v", "@%+:,./-_", "$HOME", "*"] {
  print f"[{shlex.quote(word)}]"
}
print (shlex.join(["echo", "a=b", "", "it's", "--x=1", "plain"]))
print f"[{shlex.join([])}]"
pure q(s: Str) -> Str { shlex.quote(s) }
print (q("x y"))
