run sh -c "echo e >&2" 2> e.txt
print ${p"e.txt".read_text()?}
