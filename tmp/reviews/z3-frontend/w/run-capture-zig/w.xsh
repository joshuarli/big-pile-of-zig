let c = run.capture.text sh -c "echo o; echo e >&2; exit 3"
print ${c?.stdout} ${c?.stderr}
