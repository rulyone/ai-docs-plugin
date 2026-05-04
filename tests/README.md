# Plugin tests

Bash scripts are tested with [bats-core](https://bats-core.readthedocs.io/) and lint-checked with [shellcheck](https://www.shellcheck.net/).

Run all tests (recurse into subdirectories — `bats` does not by default):
```bash
bats -r tests/
```

Lint all scripts:
```bash
shellcheck $(find skills hooks -name '*.sh')
```

Test layout mirrors source:
- `tests/skills/<name>/<script>.bats` — per-script tests
- `tests/hooks/<hook>.bats` — per-hook tests
- `tests/integrity.bats` — plugin-level static checks (cross-file consistency that only surfaces at runtime in Claude Code, e.g. SKILL.md `subagent_type` references)
- `tests/helpers.bash` — shared `setup`/`teardown` and stubs
