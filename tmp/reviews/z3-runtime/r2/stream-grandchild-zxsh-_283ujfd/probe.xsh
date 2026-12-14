let s = run.stream --text sh -c "(sleep 0.4; printf 'grandchild\\n') & printf 'parent\\n'" ?
for line in s { print $line }
