#!/usr/bin/env bash
# Restaure une sauvegarde chiffrée.
# Usage : AGE_CLE_PRIVEE=chemin/de/la/cle scripts/restaurer.sh [--forcer] FICHIER
#
# Codes de sortie : 2 mauvais usage, 3 empreinte fausse, 4 déchiffrement
# impossible ou contenu incomplet, 5 base non vide.
set -euo pipefail

refuser() {
  local code="$1"
  shift
  echo "Refus : $*" >&2
  exit "$code"
}

base_sql() {
  docker compose exec -T db psql -X -q -v ON_ERROR_STOP=1 -U notes -d notes "$@"
}

dechiffrer() {
  age --decrypt --identity "$cle" "$fichier" | gunzip
}

forcer=non
if [[ "${1:-}" == --forcer ]]; then
  forcer=oui
  shift
fi
[[ $# -eq 1 ]] || refuser 2 "usage : restaurer.sh [--forcer] FICHIER"
[[ -f "$1" ]] || refuser 2 "fichier introuvable : $1"
[[ -f "${AGE_CLE_PRIVEE:-}" ]] || refuser 2 "AGE_CLE_PRIVEE doit désigner le fichier de la clé privée"
fichier="$(realpath -- "$1")"
cle="$(realpath -- "$AGE_CLE_PRIVEE")"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# 1. Empreinte : détecte un fichier abîmé pendant le stockage ou la copie.
[[ -f "$fichier.sha256" ]] || refuser 3 "empreinte absente : $fichier.sha256"
attendue="$(cut -d ' ' -f 1 "$fichier.sha256")"
calculee="$(sha256sum "$fichier" | cut -d ' ' -f 1)"
[[ "$attendue" == "$calculee" ]] || refuser 3 "l'empreinte ne correspond pas, sauvegarde abîmée"

# 2. Lecture complète à blanc, avant de toucher à la base. Sans elle, une erreur
#    à mi-chemin laisserait psql valider un début de restauration.
if ! dechiffrer | tail -n 10 | grep -- '^-- PostgreSQL database dump complete' >/dev/null; then
  refuser 4 "déchiffrement impossible ou sauvegarde incomplète"
fi

# 3. Protection des données en place.
tables="$(base_sql -At -c "SELECT count(*) FROM information_schema.tables
  WHERE table_schema NOT IN ('pg_catalog', 'information_schema')" </dev/null)"
if [[ "$tables" != 0 && "$forcer" != oui ]]; then
  refuser 5 "la base n'est pas vide ; ajouter --forcer pour l'écraser"
fi

# 4. Une seule transaction, nettoyage compris : tout passe, ou rien ne change.
{
  if [[ "$tables" != 0 ]]; then
    echo 'DROP SCHEMA public CASCADE; CREATE SCHEMA public AUTHORIZATION pg_database_owner;'
  fi
  dechiffrer
} | base_sql --single-transaction -o /dev/null

echo "Base restaurée depuis $(basename "$fichier")."
