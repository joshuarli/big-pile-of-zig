run sh -c "test \"\$(ps -o pgid= -p \$\$ | tr -d ' ')\" = \$\$ && echo own group"
