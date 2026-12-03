#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Porthole is now Open0, and its installer lives at https://open0.dev/install.sh.
# This old address hands over to it, so `curl ... | sh` with the old link still works.
set -eu
script=$(curl -fsSL --proto '=https' --proto-redir '=https' https://open0.dev/install.sh) || {
  printf 'Could not reach open0.dev. Get the Mac app from https://github.com/h4ux/porthole/releases\n' >&2; exit 1; }
printf '%s\n' "$script" | sh
