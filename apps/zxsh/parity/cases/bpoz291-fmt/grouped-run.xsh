let make = "make"
let cc = "cc"
run (
$make
"ARCH=arm64"
f"CC={cc}"
"Image"
)?
