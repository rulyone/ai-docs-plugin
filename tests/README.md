# Plugin tests

Bash scripts are tested with [bats-core](https://bats-core.readthedocs.io/) and lint-checked with [shellcheck](https://www.shellcheck.net/).

Run all tests:
```bash
bats tests/
```

Lint all scripts:
```bash
shellcheck $(find skills hooks -name '*.sh')
```

Test layout mirrors source:
- `tests/skills/<name>/<script>.bats` — per-script tests
- `tests/hooks/<hook>.bats` — per-hook tests
- `tests/helpers.bash` — shared `setup`/`teardown` and stubs
