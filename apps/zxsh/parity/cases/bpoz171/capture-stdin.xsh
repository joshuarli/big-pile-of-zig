run sh -c "printf abc > in.txt"
let c = run.capture --text tr a-z A-Z < in.txt
print "[${c.stdout}] ${c.status.ok}"
