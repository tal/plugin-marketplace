#!/usr/bin/env bash

# setup-status.sh — has this project set up the deploy skill?
#
# Usage: setup-status.sh
#
# "Set up" means the repo has a `.config/deploy.yml` at its git top level,
# whatever is in it (an invalid file still counts: config mode can fix it).
# SKILL.md's Step 0 injects this script's output, so the model knows before
# reading anything else whether the skill applies to this project.
#
# Prints one key=value line on stdout:
#   deploy_setup=configured config=<absolute path>
#   deploy_setup=not-configured config=<absolute path it would live at>
#   deploy_setup=no-repo                         (not inside a git checkout)
#
# Always exits 0, so the injected line is never replaced by an error.

top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""

if [ -z "$top" ]; then
  echo "deploy_setup=no-repo"
elif [ -f "$top/.config/deploy.yml" ]; then
  echo "deploy_setup=configured config=$top/.config/deploy.yml"
else
  echo "deploy_setup=not-configured config=$top/.config/deploy.yml"
fi
