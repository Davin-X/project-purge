# Contributing

Bug reports and pull requests are welcome. To report a security problem, follow
[SECURITY.md](SECURITY.md) instead of opening an issue.

## Build and test

You need macOS 13 or later and a full Xcode install (the tests use XCTest).

```sh
swift build
swift test
```

## The rules that don't bend

- Nothing is ever deleted permanently. Cleaning only moves items to the Trash.
- Only items the user selected and confirmed are moved, after being checked again.
- Never test against real folders. Use temporary ones, or only `--scan` and `--plan`.
- Nothing about the user's files leaves their Mac.

## Pull requests

- Branch from `main`, named like `fix/…`, `feature/…`, `docs/…` or `chore/…`.
- Keep one change per pull request, and add a test for new logic.
- `main` only changes through a pull request with the **Build and test** check passing.

## Refresh the app screenshots

Use full Xcode on a Mac with a Retina display. The exporter renders both themes
from synthetic data in an offscreen SwiftUI window. It does not scan projects.

```sh
mkdir -p .build/demo
PURGE_SCREENSHOTS="$PWD/.build/demo" swift test --filter DemoScreenshots
```

Inspect both images before copying them to `docs/images/`. Check contrast,
cropping, the sidebar and the selected total. Update the dimensions and alt
text in `docs/index.html` and the README when the fixture changes.

## Release smoke tests

Run `PURGE_SMOKE=1 swift test --filter ReleaseSmokeTests` on macOS to verify
a real Trash round trip and GitHub's latest stable release endpoint. The test
creates a temporary project, moves only its generated dependency folder,
reloads an isolated history file, restores the folder and checks the contents.
The sidebar test uses simulated releases and isolated preferences. Without
`PURGE_SMOKE=1`, the two live tests are skipped.
