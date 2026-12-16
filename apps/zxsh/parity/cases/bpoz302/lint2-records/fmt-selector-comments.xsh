var rows = [{count: 1}]
rows[if true { # selector
  0
} else { 0 }].count += 1 # update
rows[if true {
  0
} else { 0 }].count += 1
