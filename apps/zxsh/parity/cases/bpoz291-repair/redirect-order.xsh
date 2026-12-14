proc mark(label: Str, value: Str) [io] -> Str {
  print $label
  return value
}
let captured = run.capture --text ${mark("tail-target", "sh")} -c "printf ignored" ${mark("tail-before-redirection", "before")} > ${mark("tail-redirection", "/dev/null")} ${mark("tail-after-redirection", "after")}
assert captured.stdout == ""
