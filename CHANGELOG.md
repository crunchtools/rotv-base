# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/) and this project adheres to
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- ci.yml's `gate` job gains `id-token: write`, so sdlc's scott-rules check can ask the Ashigaru Desk whether Scott approved a fenced rule change (a2271).

## [2.0.1] - 2026-12-02

### Fixed

- Node.js has its full ICU data again (`nodejs-full-i18n`), which 2.0.0 lost
  when weak dependencies were turned off to keep RHEL's npm out. Without it,
  `Intl` fell back to en-US, which broke rotv's Eastern-time date handling, and
  Umami's prisma CLI segfaulted, so analytics never started. The image contract
  now requires the ICU data file, and the build fails unless 03:00 UTC on 10 October
  formats in New York time, en-CA, as 2026-10-09.

## [2.0.0] - 2026-12-02

### Added

- The rotv base image has its own repository, moved with its history from
  crunchtools/rotv's `Containerfile.base` (rotv 233c1a20dcf8f6740ad16b8420a37889f009924e).
  It publishes `quay.io/crunchtools/rotv-base` as before (a2158).
- Umami is fetched by the commit its release tag names, not the tag, and both of
  its pnpm installs are frozen to locks committed under `umami/`, with the
  security overrides applied. Renovate moves Umami's tag and commit together,
  pnpm, npm, and `umami/runtime`'s packages.

### Security

- Umami's cross-spawn is pinned to 6.0.7 and 7.1.2, and the image ships npm 11
  in place of RHEL's nodejs-npm, which bundles cross-spawn 7.0.6
  (GHSA-ghv9-86vm-4v8m, critical). `npm` moves to `/usr/local/bin/npm`.
