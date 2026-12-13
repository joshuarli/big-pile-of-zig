atomically replace p"generated" as partial {
  partial.write("done")?
}
print ${p"generated".read_text()?}
