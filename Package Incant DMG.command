#!/bin/bash
cd "$(dirname "$0")"
./package.sh
echo
echo "Press return to close this window."
read -r _
