test test_a_leader_exits {
  run /bin/sh -c "trap '' TERM; (sleep 1; touch exits-survived) & trap 'touch exits-term; exit 0' TERM; touch exits-ready; while :; do :; done"
}

test test_b_leader_holds {
  run /bin/sh -c "trap '' TERM; (sleep 4; touch holds-survived) & touch holds-ready; while :; do :; done"
}
