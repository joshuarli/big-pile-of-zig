let c = run.capture.text sh -c "exit 3"
print ${c?.status.exited_with(3)}
