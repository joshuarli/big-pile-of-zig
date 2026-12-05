let c = run.capture --text LC_ALL=C A=x printenv A
print ${c.stdout}
