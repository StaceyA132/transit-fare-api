#!/bin/bash
# EC2 user data for Amazon Linux 2023. Paste this into "Advanced details > User data"
# when launching the instance. It installs Docker, adds swap (Oracle needs about 2 GB of
# memory), clones the repo and starts the stack. Progress is logged to /var/log/fare-setup.log.
set -euxo pipefail
exec > >(tee -a /var/log/fare-setup.log) 2>&1

REPO_URL="https://github.com/StaceyA132/transit-fare-api.git"
APP_DIR="/opt/transit-fare-api"
COMPOSE_VERSION="v2.32.4"

# 2 GB swap so Oracle Database Free fits on a small instance.
if [[ ! -f /swapfile ]]; then
    dd if=/dev/zero of=/swapfile bs=1M count=2048
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
fi

dnf install -y docker git cronie
systemctl enable --now docker crond
usermod -aG docker ec2-user

# Docker Compose v2 plugin (not packaged for Amazon Linux 2023).
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL "https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/docker-compose-linux-$(uname -m)" \
    -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

if [[ ! -d "$APP_DIR" ]]; then
    git clone "$REPO_URL" "$APP_DIR"
fi
chown -R ec2-user:ec2-user "$APP_DIR"

# Serve on port 80 so the site opens without a port number.
cd "$APP_DIR"
if [[ ! -f .env ]]; then
    cp .env.example .env
    rand() { tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16; }
    sed -i -e "s/^ORACLE_PASSWORD=.*/ORACLE_PASSWORD=Sys$(rand)/" \
           -e "s/^DB_PASSWORD=.*/DB_PASSWORD=App$(rand)/" \
           -e "s/^APP_PORT=.*/APP_PORT=80/" .env
    chmod 600 .env
    chown ec2-user:ec2-user .env
fi

sudo -u ec2-user ./scripts/setup.sh

# Nightly Data Pump backup at 07:00 UTC (2 AM New York time).
echo "0 7 * * * ec2-user cd ${APP_DIR} && ./scripts/backup.sh >> /var/log/fare-backup.log 2>&1" > /etc/cron.d/fare-backup
touch /var/log/fare-backup.log && chown ec2-user /var/log/fare-backup.log
