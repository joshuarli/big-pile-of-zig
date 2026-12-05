let a = run.text --timeout=5s --accept=[3] sh -c "printf x; exit 3"
let b = run.text --accept=[3] --timeout=5s sh -c "printf y; exit 3"
print "${a}${b}"
