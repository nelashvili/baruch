#!/bin/bash
# Shows how often each release was downloaded from GitHub: ./downloads.sh
# New installs and Baruch's own updates are apart. GitHub counts downloads, not people, and keeps no history: a file that is
# deleted or uploaded again starts from 0.
set -euo pipefail
{
  printf 'File\tNew\tUpdates\n'
  gh api --paginate 'repos/nelashvili/baruch/releases?per_page=100' --jq '.[].assets[] | [.name, .download_count] | @tsv' |
    awk -F'\t' -v OFS='\t' '/-update\./ { print $1, "", $2; updates += $2; next } { print $1, $2, ""; new += $2 } END { print "Total", new + 0, updates + 0 }'
} | awk -F'\t' '{ printf "%-28s %8s %8s\n", $1, $2, $3 }'
