#!/usr/bin/env bash
# Full test suite: lint + unit + integration. Runs inside the runner container.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
rc=0
echo "### shellcheck"
make -s lint && echo "  shellcheck clean" || rc=1
echo; echo "### unit tests"
bash tests/unit.sh || rc=1
echo; echo "### integration tests"
bash tests/integration/run.sh || rc=1
exit $rc
