#!/bin/sh
# mac/scripts/route_test.sh basic|rules   (the app must be running: mac/scripts/run-app.sh)
exec python3 "$(dirname "$0")/route_test.py" "$@"
