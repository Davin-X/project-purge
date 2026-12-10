# Security Policy

## Reporting a vulnerability

Please report suspected vulnerabilities privately through GitHub's private
vulnerability reporting on this repository rather than opening a public issue.

Include the Project Purge version (or commit, for a source build), the command or screen that
triggers the problem, and what file operation you expected versus what
happened. Reports about unintended file moves, deletions, or path handling
are especially important: Project Purge's core promise is that it never
permanently deletes a file and only moves explicitly selected findings to the
Trash after revalidation (see the README's "Plan and clean" section).

There is no published response-time commitment yet. If the repository has no
private reporting enabled, open a public issue with a minimal, non-sensitive
reproduction (paths and file contents from your machine are not needed).

## Supported versions

Only the latest release and the latest commit on `main` are supported.
Pre-releases (`0.0.x`) are for testing.
