# Conformance

Compares awsm-wit with `wasm-tools` and fails on any difference.

```bash
crystal build conformance/wit_runner.cr -o wit_runner
crystal run conformance/run.cr -- ./wit_runner
```

It needs git, and `wasm-tools` 1.264.0 on `PATH` or in `WASM_TOOLS`. The inputs are fetched by commit into `conformance/.work`, as `corpus.cr` says:

| Group | Input |
| --- | --- |
| `ui` | The tests of `wit-parser`, with the results that come with them, and its invalid files |
| `interfaces` | The packages that `wit-component` tests its encoding with, as text and as components |
| `components` | The components that `wit-component` builds in its tests; the world of each is read |
| `wasi` | Every package of the WASI releases 0.2.0 to 0.2.12 and 0.3.0 to 0.3.3 |

| Check | Meaning |
| --- | --- |
| `rejected` | Invalid input is rejected |
| `resolved` | A package resolves to the same, including documentation and feature gates |
| `printed` | Its files mean the same to `wasm-tools` after awsm-wit printed them |
| `written` | So does the resolved package, printed as a single file |
| `encoded` | `wasm-tools` reads the same from awsm-wit's encoding as from its own |
| `decoded` | awsm-wit reads the same from both encodings |

There is no list of known failures. Two components are excluded, `custom-page-sizes` and `adapt-custom-page-sizes`: their modules use a proposal that is not part of WebAssembly 3.0, and what they say about WIT is also in other tests.

## Runner

`wit_runner.cr` answers jobs, one JSON object per line on stdin, with one line each. `{"path": ..., "features": [...]}` resolves a package and answers `{"packages": ...}`: interfaces and worlds by name, with every reference to a type written as `["name", interface, type]`. `resolved_packages.cr` brings the JSON of `wasm-tools` into the same form. A job can also name files to `write` the printed and to `encode` the binary package to. `{"print": ...}` only parses and prints a file. Errors are answered with `{"error": ...}`; anything else that is raised, and a runner that dies or hangs, counts as a failure.

## Componentizer

`run_componentize.cr` compares the components that `WIT::Componentizer` makes with those of `wasm-tools component new`: both must be valid and have the same world and the same canonical definitions.

```bash
crystal build conformance/componentize.cr -o componentize
crystal run conformance/run_componentize.cr -- ./componentize
```

| Group | Input |
| --- | --- |
| `cases` | The tests of `wit-component`, including modules that must be rejected |
| `dummies` | A module for each world of these tests, with synchronous functions, callbacks, and neither |

`UNSUPPORTED` in the script lists the tests that need what the componentizer does not support, with the error that each must be rejected with. Tests that link libraries are counted but not run.
