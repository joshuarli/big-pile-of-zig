for item in ([1] |> map { . + 1 }) { print $item; break }
