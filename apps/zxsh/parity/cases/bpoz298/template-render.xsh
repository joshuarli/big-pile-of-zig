let data = {name: "Ada", hosts: ["one", "two"], vars: {B: "2", A: "1"}, optional: null}
assert template.render("{{.name | upper}}:{{range $index, $host := .hosts}}{{$index}}={{$host}};{{end}}", data)? == "ADA:0=one;1=two;"
assert template.render("{{range $key, $value := .vars}}{{$key}}={{$value}} {{end}}", data)? == "A=1 B=2 "
assert template.render("{{define \"name\"}}{{.}}{{end}}{{template \"name\" .name}}", data)? == "Ada"
assert template.render("a {{- /* remove whitespace */ -}} b {{.optional | default \"none\"}}", data)? == "ab none"
assert template.render("{{if true}}yes{{else if false}}no{{else}}never{{end}}", data)? == "yes"
test.error_kind(template.render("{{.missing}}", data), "template-render")
test.error_kind(template.render("{{if false}}{{shell .}}{{end}}", data), "template-syntax")
match template.render("zero\n  {{.missing}}", data) {
  Ok(_) => print "unexpected success"
  Err(e) => print $e.message
}
