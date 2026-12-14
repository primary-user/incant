#!/bin/bash
cd "$(dirname "$0")"
./build.sh
echo
echo "Press return to close this window."
read -r _
