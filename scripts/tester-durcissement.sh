#!/usr/bin/env bash
# Applique le durcissement deux fois, puis contrôle l'état réel de la machine.
# Réservé à une machine jetable : le script modifie SSH et le pare-feu.
# Les fonctions de contrôle sont appelées par attendre(), shellcheck les croit inutilisées.
# shellcheck disable=SC2317
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
  echo "Refus : ce test modifie la machine, il ne tourne que dans GitHub Actions." >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")/../ansible"
export ANSIBLE_NOCOLOR=1

echec() { echo "ÉCHEC : $*" >&2; exit 1; }

# La machine de GitHub n'est pas administrée par SSH : pas de clé à vérifier.
appliquer() {
  ansible-playbook -i localhost, -c local -e durcissement_verifier_cle=false playbook.yml
}

# Vérifie qu'une commande donne exactement le résultat attendu.
attendre() {
  local libelle="$1" attendu="$2" obtenu
  shift 2
  obtenu="$("$@")" || echec "$libelle : la commande a échoué"
  [[ "$obtenu" == "$attendu" ]] || echec "$libelle : « $attendu » attendu, « $obtenu » obtenu"
  echo "OK : $libelle"
}

sshd_effectif() { sudo sshd -T | awk -v cle="$1" '$1 == cle { print $2 }'; }
ports_ouverts() { sudo ufw status | awk '/ALLOW/ && !/\(v6\)/ { print $1 }' | sort -n | paste -sd ' '; }
politique_entrante() { sudo ufw status verbose | awk '/^Default:/ { print $2 }'; }
regles_audit() { sudo auditctl -l | grep -c -E '(-k |key=)(comptes|sudo|ssh)$'; }
apt_valeur() { apt-config dump | awk -F '"' -v cle="$1 " '$1 == cle { print $2 }'; }

echo "== Premier passage"
appliquer

echo "== Deuxième passage : rien ne doit changer"
sortie="$(appliquer)" || { echo "$sortie"; echec "le deuxième passage a échoué"; }
echo "$sortie"
grep -E 'changed=0 +unreachable=0 +failed=0' <<<"$sortie" >/dev/null \
  || echec "le deuxième passage a modifié la machine"
echo "OK : changed=0"

echo "== État réel de la machine"
attendre "SSH refuse root" no sshd_effectif permitrootlogin
attendre "SSH refuse les mots de passe" no sshd_effectif passwordauthentication
attendre "SSH accepte les clés" yes sshd_effectif pubkeyauthentication
attendre "SSH refuse les tunnels TCP" no sshd_effectif allowtcpforwarding
attendre "SSH refuse les tunnels vers un socket" no sshd_effectif allowstreamlocalforwarding
attendre "seuls 22, 80 et 443 sont ouverts" "22/tcp 80/tcp 443/tcp" ports_ouverts
attendre "le reste est refusé en entrée" deny politique_entrante
attendre "auditd surveille 7 chemins" 7 regles_audit
attendre "mises à jour automatiques actives" 1 apt_valeur APT::Periodic::Unattended-Upgrade
attendre "redirections ICMP ignorées" 0 sysctl -n net.ipv4.conf.all.accept_redirects
attendre "messages du noyau réservés à root" 1 sysctl -n kernel.dmesg_restrict
for service in ssh ufw fail2ban auditd unattended-upgrades; do
  attendre "service $service actif" active systemctl is-active "$service"
done

# fail2ban répond quelques secondes après son démarrage.
for _ in $(seq 1 15); do
  if sudo fail2ban-client status sshd >/dev/null 2>&1; then
    echo "OK : fail2ban surveille SSH"
    echo "RÉUSSI : machine durcie, deuxième passage sans changement."
    exit 0
  fi
  sleep 1
done
echec "fail2ban ne surveille pas SSH"
