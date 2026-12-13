#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test-rm-template.sh: runs test-rm-template.mjs under node --test. The doctor lists
# commands as "<interpreter> <script>" and names each by the script; a flag in second
# place ("node --test x") breaks that naming and stops the whole doctor.
exec node --test "$(dirname "$0")/test-rm-template.mjs"
