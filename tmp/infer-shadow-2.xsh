pure selected(outcome: Result[Int]) { var value = 0; while let Ok(selected) = outcome { value += selected; break }; value }
