#!/usr/bin/env bash
set -euo pipefail

# Outputs (0_Builds) and intermediate files (0_Temp)

cd "$(dirname "$0")"

rm -rf ./0_Builds ./0_Temp
