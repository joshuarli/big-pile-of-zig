proc preserve(value) [] -> Result[Int] { let _ = value; 7 }
print ${preserve(4)?} ${preserve("word")?}
