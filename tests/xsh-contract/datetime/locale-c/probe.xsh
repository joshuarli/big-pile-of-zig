var out = ""
for name in ["C", "POSIX"] {
  let numeric = system.locale_numeric_info(name)?
  out = out + f"{name}-decimal {numeric.decimal_point.utf8()?}\n"
  out = out + f"{name}-thousands {numeric.thousands_separator.utf8()?}\n"
  let info = system.locale_time_info(name)?
  var months = ""
  for month in info.abbreviated_months {
    months = months + month.utf8()? + " "
  }
  out = out + f"{name}-months {months}\n"
}
test.error_kind(system.locale_numeric_info(""), "locale-name")
test.error_kind(system.locale_time_info("C\0suffix"), "locale-name")
test.error_kind(system.locale_numeric_info("xsh_nonexistent_locale.UTF-8"), "locale-unavailable")
test.error_kind(system.locale_time_info("xsh_nonexistent_locale.UTF-8"), "locale-unavailable")
out = out + "errors checked\n"
p"effects/locale-c.txt".write(out)
io.write_stdout(out)?
