let s = run.status FOO=bar printenv NOPE
print ${s.exited_with(1)}
