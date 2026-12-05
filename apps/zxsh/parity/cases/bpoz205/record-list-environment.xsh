proc main() {
  for row in [
    {args: ["-L"], vars: {PWD: "/logical"}},
    {args: [], vars: {PWD: "/logical", POSIXLY_CORRECT: "1"}},
  ] {
    print ${"POSIXLY_CORRECT" in row.vars}
  }
}
