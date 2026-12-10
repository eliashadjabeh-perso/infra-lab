#!/usr/bin/env bash
# Rejoue les commandes du README dans un Ubuntu 24.04 vierge.
# La ligne d'installation est lue dans le README : si elle casse, la CI le voit.
# Réservé à une machine jetable : Docker dans Docker demande tous les droits.
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
  echo "Refus : ce test ne tourne que dans GitHub Actions." >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Dans un conteneur, on est déjà root et sudo n'existe pas.
installation="$(grep -m 1 '^sudo apt-get update' README.md | sed 's/sudo //g')"
echo "Installation : $installation"

# shellcheck disable=SC2016 # les variables sont lues dans le conteneur
docker run --rm --privileged --cgroupns=host \
  --volume /var/lib/docker --volume "$PWD:/depot:ro" \
  --env DEBIAN_FRONTEND=noninteractive --env INSTALLATION="$installation" \
  ubuntu:24.04 bash -euo pipefail -c '
    eval "$INSTALLATION" >/tmp/installation.log 2>&1 || { cat /tmp/installation.log; exit 1; }

    # Un conteneur n a pas systemd : on démarre Docker à la main.
    dockerd >/tmp/dockerd.log 2>&1 &
    for essai in $(seq 1 30); do
      docker info >/dev/null 2>&1 && break
      [ "$essai" -lt 30 ] || { tail -n 30 /tmp/dockerd.log; exit 1; }
      sleep 1
    done

    git config --global --add safe.directory "*"
    git clone --quiet file:///depot /tmp/infra-lab
    cd /tmp/infra-lab
    ./scripts/tester-restauration.sh
  '
