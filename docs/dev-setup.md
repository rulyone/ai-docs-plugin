# Dev setup

Notes for working on the `ai-docs` plugin itself (not for end users — see top-level `README.md` once it lands for that).

## Manual plugin testing

Launch a Claude Code session with this repo loaded as a plugin for that session only. From the repo root:

```bash
claude --plugin-dir "$(pwd)"
```

Or from anywhere, pass the absolute path to your local clone:

```bash
claude --plugin-dir /path/to/your/clone/of/ai-docs-plugin
```

The plugin's skills appear under the `ai-docs` namespace. Verify with `/skills` — `mermaid` (and any other skills added in later phases) should be listed.

To make this less repetitive, alias it in your shell (substitute your own clone path):

```bash
# ~/.zshrc
alias ai-docs-claude='claude --plugin-dir /path/to/your/clone/of/ai-docs-plugin'
```

### Why not `/plugin install`?

For a single-plugin repo where the plugin IS the marketplace dir (no `./plugins/<name>/` subdir layout), the `/plugin marketplace add` + `/plugin install` flow is awkward — Claude Code's marketplace schema expects plugins to live in subdirectories and rejects `"source": "."`. `--plugin-dir` skips marketplace ceremony entirely.

End-user install (after we publish) will use a `github` source from a marketplace pointing at this repo. That's a Phase 7 concern — TBD when we ship.

## Running the test suite

Prerequisites: `bats-core` and `shellcheck` (install once via `brew install bats-core shellcheck`).

```bash
bats tests/                                    # run all bats tests
shellcheck $(find skills hooks -name '*.sh')   # lint all bash scripts
```

See [`tests/README.md`](../tests/README.md) for the test-layout convention.
