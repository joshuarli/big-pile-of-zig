err[check.display-conversion]: value of type `Int?` cannot be displayed by print
  inspect.xsh:7:36
  if let Err(error) = failed { print $error.errno }
                                     ^^^^^^^^^^^^ this value is `Int?`

err[check.display-conversion]: value of type `Int?` cannot be displayed by print
  inspect.xsh:10:36
  if let Err(error) = second { print $error.errno }
                                     ^^^^^^^^^^^^ this value is `Int?`
