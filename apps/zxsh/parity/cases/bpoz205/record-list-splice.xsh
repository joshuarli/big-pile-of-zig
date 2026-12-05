let extra = [{vars: {PWD: "/", POSIXLY_CORRECT: "1"}}]
for row in [{vars: {PWD: "/"}}, @extra] {
  print ${"POSIXLY_CORRECT" in row.vars}
}
