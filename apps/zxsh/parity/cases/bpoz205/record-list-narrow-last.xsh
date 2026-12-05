let rows = [
  {args: [], vars: {PWD: "/", POSIXLY_CORRECT: "1"}},
  {args: ["-L"], vars: {PWD: "/"}},
]
for row in rows {
  print ${"POSIXLY_CORRECT" in row.vars}
}
