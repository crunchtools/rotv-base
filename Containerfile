# Base infrastructure layer for Roots of The Valley
# Contains: PostgreSQL 17, Node.js, Playwright/Chromium, Umami analytics
# Published as quay.io/crunchtools/rotv-base; crunchtools/rotv builds FROM it

# Umami (#637): self-hosted, cookieless analytics served first-party at /stats.
# Built here, on the same glibc userland as the runtime, so normal app builds
# never pay for a Next.js build. Mirrors upstream's Dockerfile (builder +
# runner stages) at the pinned commit, which is what UMAMI_VERSION tags; Renovate
# moves the two together. BASE_PATH is baked in at build time.
# Both installs are frozen to locks committed here, under umami/: app/ is
# Umami's own workspace with our overrides, re-locked (`pnpm install
# --lockfile-only` at UMAMI_COMMIT), and runtime/ is the prisma CLI and client.
# A Umami bump re-locks app/ in the same change. The overrides floor sharp at
# 0.35.5 (GHSA-wq5f-xc86-pv6w), cross-spawn at 6.0.7 and 7.1.2
# (GHSA-ghv9-86vm-4v8m), and effect at 3.22.1 (GHSA-7589-6fvf-x4pw); drop each
# when what pins the old version ships the fix.
FROM quay.io/crunchtools/ubi10-core:latest AS umami
ARG UMAMI_VERSION=3.4.1
ARG UMAMI_COMMIT=559e3c607c23d2c72d9bd4f6481bda428255323c
ARG PNPM_VERSION=12.10.0
RUN dnf install -y nodejs npm tar gzip && dnf clean all && \
    npm install -g pnpm@${PNPM_VERSION}
WORKDIR /build
RUN curl -fsSL "https://github.com/umami-software/umami/archive/${UMAMI_COMMIT}.tar.gz" \
      | tar xz --strip-components=1
COPY umami/app/pnpm-workspace.yaml umami/app/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile && \
    cp docker/proxy.ts src/
ENV BASE_PATH=/stats \
    NEXT_TELEMETRY_DISABLED=1 \
    DATABASE_URL=postgresql://user:pass@localhost:5432/dummy
RUN pnpm build:docker
# Runtime layout: prisma CLI + client for check-db's `prisma migrate deploy`,
# then the standalone server layered on top (same order as upstream's runner).
WORKDIR /opt/umami
COPY umami/runtime/package.json umami/runtime/pnpm-workspace.yaml umami/runtime/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile && \
    cp -a /build/public /build/prisma /build/prisma.config.ts /build/scripts /build/generated /build/geo ./ && \
    cp -a /build/.next/standalone/. ./ && \
    mkdir -p .next && cp -a /build/.next/static .next/static

FROM quay.io/crunchtools/ubi10-core:latest

LABEL maintainer="fatherlinux"
LABEL description="ROTV Base - PostgreSQL 17, Node.js, Playwright infrastructure, Umami"
LABEL version="2.0.1"

COPY --from=umami /opt/umami /opt/umami

# Install systemd, Node.js, and Chromium dependencies for Playwright.
# npm is npm 11 from the registry, not RHEL's nodejs-npm: that one bundles
# cross-spawn 7.0.6 (GHSA-ghv9-86vm-4v8m) and npm 11 bundles none. The RPM only
# bootstraps it and is removed in the same layer, so no copy of it ships.
# Nothing requires nodejs-npm (nodejs only recommends it). With weak deps off,
# nodejs-full-i18n, which nodejs also only recommends, is named: without its ICU
# data Intl falls back to en-US and Umami's prisma CLI segfaults.
ENV NPM_CONFIG_PREFIX=/usr/local
RUN dnf install -y --setopt=install_weak_deps=False nodejs nodejs-full-i18n nodejs-npm procps-ng \
    # Playwright/Chromium system dependencies
    nspr nss alsa-lib atk cups-libs gtk3 \
    libXcomposite libXdamage libXrandr libxkbcommon \
    mesa-libgbm pango libdrm \
    libxshmfence libX11 libXext libXfixes \
    && npm install -g npm@11.21.3 \
    && dnf remove -y nodejs-npm \
    && dnf clean all \
    && test ! -e /usr/lib/node_modules_22/npm \
    && /usr/local/bin/npm --version \
    && node -e 'const d = new Intl.DateTimeFormat("en-CA", {timeZone: "America/New_York"}).format(new Date(Date.UTC(2026, 9, 10, 3))); if (d !== "2026-10-09") { console.error(`Intl has no full ICU data: en-CA gave ${d}`); process.exit(1); }'

# Configure systemd for container use
# Remove unnecessary systemd units to reduce overhead
RUN (cd /lib/systemd/system/sysinit.target.wants/; for i in *; do [ $i == systemd-tmpfiles-setup.service ] || rm -f $i; done); \
    rm -f /lib/systemd/system/multi-user.target.wants/*;\
    rm -f /etc/systemd/system/*.wants/*;\
    rm -f /lib/systemd/system/local-fs.target.wants/*; \
    rm -f /lib/systemd/system/sockets.target.wants/*udev*; \
    rm -f /lib/systemd/system/sockets.target.wants/*initctl*; \
    rm -f /lib/systemd/system/basic.target.wants/*;\
    rm -f /lib/systemd/system/anaconda.target.wants/*;

# Install Playwright globally and record version for app layer to match
# This ensures the npm package and browser binaries are always in sync
RUN npm install -g playwright && npx playwright install chromium
RUN npm list -g playwright --depth=0 | grep playwright | awk -F@ '{print $2}' > /etc/playwright-version

# Add PostgreSQL 17 + PostGIS from official pgdg repository
# RHSM registration provides RHEL BaseOS/AppStream (required for boost-serialization → SFCGAL → postgis35_17)
# EPEL provides additional PostGIS dependencies (hdf5, xerces-c)
# The same entitlement provides the virtual display (Weston + Xwayland, CRB's
# turbojpeg) so an app build without it, a Dependabot PR, still carries them (a1018).
# PGDG publishes per RHEL minor and lags the base: UBI 10 is 10.3, PGDG stops
# at rhel-10.2 (404). The sed pins its repos to 10.2 until it catches up.
RUN --mount=type=secret,id=activation_key \
    --mount=type=secret,id=org_id <<'EOF'
set -euo pipefail
if [ -s /run/secrets/activation_key ] && [ -s /run/secrets/org_id ]; then
    subscription-manager register \
        --activationkey="$(cat /run/secrets/activation_key)" \
        --org="$(cat /run/secrets/org_id)"
    trap 'subscription-manager unregister || true; subscription-manager clean || true' EXIT
fi
dnf install -y https://dl.fedoraproject.org/pub/epel/epel-release-latest-10.noarch.rpm
dnf install -y https://download.postgresql.org/pub/repos/yum/reporpms/EL-10-x86_64/pgdg-redhat-repo-latest.noarch.rpm
sed -i 's/\$releasever_major\.\$releasever_minor/10.2/g' /etc/yum.repos.d/pgdg-redhat-all.repo
dnf install -y postgresql17-server postgresql17 postgresql17-contrib postgis35_17
if [ -s /run/secrets/activation_key ] && [ -s /run/secrets/org_id ]; then
    dnf install -y --setopt=install_weak_deps=False \
        --enablerepo=codeready-builder-for-rhel-10-x86_64-rpms \
        weston xorg-x11-server-Xwayland
fi
test -x /usr/pgsql-17/bin/pg_ctl
dnf clean all
EOF

# Create symlinks for PostgreSQL commands
RUN ln -s /usr/pgsql-17/bin/initdb /usr/local/bin/initdb && \
    ln -s /usr/pgsql-17/bin/pg_ctl /usr/local/bin/pg_ctl && \
    ln -s /usr/pgsql-17/bin/postgres /usr/local/bin/postgres && \
    ln -s /usr/pgsql-17/bin/psql /usr/local/bin/psql && \
    ln -s /usr/pgsql-17/bin/pg_isready /usr/local/bin/pg_isready

# Create postgres user for running PostgreSQL (required - pg won't run as root)
# Container runs as root, but PostgreSQL runs as postgres user via su
RUN useradd -u 70 -m -s /bin/bash postgres || true

# Set up PostgreSQL data directory (will be bind-mounted with proper permissions)
ENV PGDATA=/data/pgdata
RUN mkdir -p /data/pgdata && chown postgres:postgres /data/pgdata

# Environment variables
ENV NODE_ENV=development
ENV PORT=8080
ENV STATIC_PATH=/app/public
ENV PGHOST=localhost
ENV PGPORT=5432
ENV PGDATABASE=rotv
ENV PGUSER=postgres

# Create systemd unit file for PostgreSQL
RUN mkdir -p /etc/systemd/system && \
    cat > /etc/systemd/system/postgresql.service <<'EOF'
[Unit]
Description=PostgreSQL 17 Database Server
After=syslog.target network.target

[Service]
Type=forking
User=postgres
Group=postgres

# Environment
Environment=PGDATA=/data/pgdata
Environment=PGPORT=5432

# Fix permissions on data directory (runs as root due to ! prefix)
ExecStartPre=+/bin/bash -c 'mkdir -p /data/pgdata && chown -R postgres:postgres /data/pgdata && chmod 700 /data/pgdata'

# Create socket directory (runs as root due to ! prefix)
ExecStartPre=+/bin/bash -c 'mkdir -p /tmp/pgsocket && chmod 1777 /tmp/pgsocket'

# Initialization script - creates DB if needed (runs as postgres user)
ExecStartPre=/bin/bash -c 'if [ ! -f /data/pgdata/PG_VERSION ]; then /usr/pgsql-17/bin/initdb -D /data/pgdata; fi'

# Start PostgreSQL
ExecStart=/usr/pgsql-17/bin/pg_ctl start -D /data/pgdata -l /tmp/postgresql.log -o "-p 5432"

# Stop PostgreSQL
ExecStop=/usr/pgsql-17/bin/pg_ctl stop -D /data/pgdata -m fast

# Restart PostgreSQL
ExecReload=/usr/pgsql-17/bin/pg_ctl reload -D /data/pgdata

# Auto-restart on failure
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

# Enable PostgreSQL service
RUN systemctl enable postgresql.service

# Use systemd as init system
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
