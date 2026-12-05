run sh -c "printf abc > in.txt"
let f = p"in.txt"
let a = run.text cat < in.txt
let b = run.text cat < $f
let c = run.text cat <$f
let d = run.text cat < /dev/null
print "[${a}][${b}][${c}][${d}]"
