for row in [{vars: {PWD: "/"}}, {vars: {POSIXLY_CORRECT: "1"}}] {
  print ${"PWD" in row.vars}
}
