#!/bin/bash
# Builds Incant and installs it to Applications without stopping to ask,
# then relaunches it.
cd "$(dirname "$0")"
INCANT_AUTO_INSTALL=1 ./build.sh
echo
echo "Done. You can close this window."
