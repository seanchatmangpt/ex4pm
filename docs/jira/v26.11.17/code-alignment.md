# code-alignment — ex4pm v26.11.17

Standing: PASS

## Identity
- Path: `/Users/sac/ex4pm`
- Branch at generation: main
- HEAD: 3c21839569d50e2039399c6b6de0bf7477e1ab0c
- Tracked files: 1128
- Tracked docs markdown: 95

## Build manifests (tracked at the commit above)
- `mix.exs`
- `package.json`
- `Dockerfile`
- `.tool-versions`
- `CLAUDE.md`
- `AGENTS.md`
- `README.md`

## Top-level layout (tracked file counts)
- `.`: 18
- `.ggen`: 3
- `.github`: 30
- `.sa2a`: 1
- `benchmarks`: 3
- `config`: 2
- `docs`: 114
- `examples`: 2
- `formal`: 8
- `ggen`: 63
- `k8s`: 7
- `lib`: 419
- `priv`: 45
- `qualification`: 32
- `receipts`: 7
- `scripts`: 66
- `test`: 270
- `test-results`: 1
- `tests`: 8
- `verification`: 29

## Prior doc waves
- `docs/jira/v26.11.10`
- `docs/jira/v26.11.12`
- `docs/jira/v26.11.16`

## Falsifiers
- Any tracked path above absent at HEAD, or a count differing from `git ls-files`.
- HEAD sha not equal to or an ancestor of the live HEAD.

## Acceptance
```bash
python3 ~/zcode-cli/scripts/docs_v261117.py validate /Users/sac/ex4pm
```
Expected: exit 0 and `PASS`.

## See Also
- `~/zcode-cli/scripts/docs_v261117.py`
