# Terminal demonstrations

Optional recordings of the shipped behaviour, written as [VHS](https://github.com/charmbracelet/vhs)
tapes. VHS is a development-only tool and nothing in the framework or the
installer depends on it.

| Tape | Shows |
| ---- | ----- |
| `install.tape` | installing into a prefix, verifying the version, `doctor`, the menu fallback and uninstalling |
| `dashboard.tape` | the interactive dashboard and a foreground task in the reference application |

Render a tape from the repository root:

```bash
vhs docs/demos/install.tape
```

The recordings are not committed: they are large binary artefacts that go stale
with every UI change, and the Bats suites are the actual proof of behaviour. A
generated `.gif` belongs in a GitHub release, not in the tree.

Both tapes use a throwaway prefix or the example application, so running them
never touches a real installation.
