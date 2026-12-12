# shellcheck shell=sh disable=SC2034
# The skill calls the process check requires (#453), by full name. verify.sh
# fails a record without one, and wave.sh names each in the worker's brief (#834).
PROCESS_SKILLS="mattpocock-skills:tdd mattpocock-skills:code-review"
