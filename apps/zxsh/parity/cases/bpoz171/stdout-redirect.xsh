let s = run.status sh -c "echo o" > out.txt
run sh -c "echo p" >> out.txt
let t = run.text cat out.txt
print "${s.ok} [${t}]"
