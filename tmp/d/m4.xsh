let total = [[1], [2]] |> fold([]) { |acc, item| acc + item }
print ${total.len()}
