#!/bin/bash
cd "$(dirname "$0")"
./Tools/make-signing-certificate.sh
echo
echo "Press return to close this window."
read -r _
