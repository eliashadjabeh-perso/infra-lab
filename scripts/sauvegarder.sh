#!/usr/bin/env bash
# Sauvegarde chiffrée de la base.
# Usage : AGE_CLE_PUBLIQUE=age1… scripts/sauvegarder.sh
#
# Le serveur ne connaît que la clé publique : il peut chiffrer ses sauvegardes,
# pas les relire. La clé privée se garde ailleurs.
set -euo pipefail
export LC_ALL=C
umask 077

: "${AGE_CLE_PUBLIQUE:?clé publique age manquante}"
A_CONSERVER=7

cd "$(dirname "${BASH_SOURCE[0]}")/.."
dossier="${DOSSIER_SAUVEGARDES:-sauvegardes}"
mkdir -p "$dossier"

fichier="$dossier/infra-lab-$(date -u +%Y%m%dT%H%M%SZ).sql.gz.age"
if [[ -e "$fichier" ]]; then
  echo "Refus : $fichier existe déjà." >&2
  exit 1
fi

# Écriture sous un nom provisoire : une sauvegarde interrompue ne laisse jamais
# un fichier qui ressemble à une sauvegarde valable. Les données ne touchent
# pas le disque en clair.
provisoire="$(mktemp "$dossier/.en-cours.XXXXXX")"
trap 'rm -f -- "$provisoire"' EXIT

docker compose exec -T db pg_dump -U notes -d notes --no-owner --no-privileges </dev/null \
  | gzip \
  | age --encrypt --recipient "$AGE_CLE_PUBLIQUE" >"$provisoire"

empreinte="$(sha256sum "$provisoire" | cut -d ' ' -f 1)"
printf '%s  %s\n' "$empreinte" "$(basename "$fichier")" >"$fichier.sha256"
mv -- "$provisoire" "$fichier"

# Rotation, seulement après une sauvegarde réussie. Les noms sont datés :
# l'ordre alphabétique est l'ordre chronologique.
shopt -s nullglob
toutes=("$dossier"/infra-lab-*.sql.gz.age)
for ((i = 0; i < ${#toutes[@]} - A_CONSERVER; i++)); do
  rm -f -- "${toutes[i]}" "${toutes[i]}.sha256"
done

echo "$fichier"
