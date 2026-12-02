# rotv-base

The base image Roots of The Valley ([crunchtools/rotv](https://github.com/crunchtools/rotv))
builds FROM: UBI 10 with PostgreSQL 17 and PostGIS, Node.js 22 with npm 11,
Playwright's Chromium, Weston and Xwayland for the headed browser, and
self-hosted Umami analytics.

Published as `quay.io/crunchtools/rotv-base`. It moved here from rotv's
`Containerfile.base` (history kept) so the base is built, scanned and published
by its own pipeline, ahead of the app that builds on it.

## Build

The build needs a Red Hat subscription for PostGIS's dependencies, so pull
requests lint and test it without building; the release's image job builds it
with the subscription, scans it, checks `tests/image/base.expect`, boots it
under systemd, and only then publishes.

    podman build --secret id=activation_key,src=key --secret id=org_id,src=org -t rotv-base .
    tests/image/contract.sh rotv-base base

## License

AGPL-3.0-or-later.
