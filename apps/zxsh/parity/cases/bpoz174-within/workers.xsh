let result = within 250ms {
  [1, 2, 3] |> par-map(jobs: 3) { |n|
    run sh -c "sleep 1.5; touch late"
    n
  } |> count()
}
time.sleep(1600ms)
print (result is Err(_))
