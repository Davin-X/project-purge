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
