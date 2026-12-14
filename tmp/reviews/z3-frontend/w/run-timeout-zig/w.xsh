let s = run.status --timeout=100ms sleep 5
print ${s?.ok()}
