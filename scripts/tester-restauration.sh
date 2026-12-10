#!/usr/bin/env bash
# Preuve de bout en bout : sauvegarder, tout détruire, restaurer, comparer.
# Puis le test inverse : toute sauvegarde abîmée doit être refusée.
#
# Le test utilise son propre projet Docker Compose (infra-lab-test), son propre
# port et des secrets créés pour l'occasion. Il ne touche pas à la démo.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

export COMPOSE_PROJECT_NAME=infra-lab-test
export HTTP_PORT=18080
url="http://127.0.0.1:$HTTP_PORT"

travail="$(mktemp -d)"
POSTGRES_PASSWORD="$(openssl rand -hex 24)"
export POSTGRES_PASSWORD
export DOSSIER_SAUVEGARDES="$travail/sauvegardes"
export AGE_CLE_PRIVEE="$travail/cle-privee.txt"
age-keygen -o "$AGE_CLE_PRIVEE" 2>/dev/null
AGE_CLE_PUBLIQUE="$(age-keygen -y "$AGE_CLE_PRIVEE")"
export AGE_CLE_PUBLIQUE

nettoyer() {
  local code=$?
  if [[ $code -ne 0 ]]; then
    echo "--- Échec (code $code), journaux des conteneurs :" >&2
    docker compose logs --tail 30 >&2 || true
  fi
  docker compose down --volumes --timeout 5 >/dev/null 2>&1 || true
  rm -rf -- "$travail"
  exit "$code"
}
trap nettoyer EXIT

etape() { printf '\n== %s\n' "$*"; }
echec() { echo "ÉCHEC : $*" >&2; exit 1; }
maintenant_ms() { date +%s%3N; }

base_sql() {
  docker compose exec -T db psql -X -At -v ON_ERROR_STOP=1 -U notes -d notes -c "$1" </dev/null
}

# Contenu exact de la table, plus la position du compteur d'identifiants.
empreinte_base() {
  local contenu compteur
  contenu="$(base_sql 'COPY (SELECT id, texte, cree_le FROM notes ORDER BY id) TO STDOUT')"
  compteur="$(base_sql 'SELECT last_value, is_called FROM notes_id_seq')"
  printf '%s\n%s\n' "$contenu" "$compteur" | sha256sum | cut -d ' ' -f 1
}

nombre_de_notes() { base_sql 'SELECT count(*) FROM notes'; }

ajouter_note() {
  curl -fsS -o /dev/null --data-urlencode "texte=$1" "$url/notes"
}

# Inverse tous les bits de l'octet situé au milieu du fichier.
abimer() {
  local position octet
  position=$(($(stat -c %s "$1") / 2))
  octet="$(od -An -tu1 -j "$position" -N 1 "$1" | tr -d ' ')"
  printf '%b' "\\x$(printf '%02x' $((octet ^ 255)))" \
    | dd of="$1" bs=1 seek="$position" conv=notrunc status=none
}

refaire_empreinte() {
  sha256sum "$1" >"$1.sha256"
}

# La restauration doit échouer avec CE code, et la base rester intacte.
doit_refuser() {
  local libelle="$1" code_attendu="$2" code=0
  shift 2
  scripts/restaurer.sh "$@" || code=$?
  [[ $code -eq $code_attendu ]] \
    || echec "$libelle : code $code_attendu attendu, code $code obtenu"
  [[ "$(empreinte_base)" == "$reference" ]] || echec "$libelle : la base a été modifiée"
  echo "OK : $libelle → refusé (code $code), base intacte"
}

etape "1. Démarrage et ajout de 100 notes"
docker compose down --volumes >/dev/null 2>&1 || true
docker compose up --detach --build --wait --quiet-pull
for i in $(seq 1 100); do
  ajouter_note "Note $i : l'été à Zürich, 100 % « testé » ; \\ \"guillemets\" 🙂"
done
[[ "$(nombre_de_notes)" == 100 ]] || echec "100 notes attendues, $(nombre_de_notes) trouvées"

etape "2. Empreinte de la base"
reference="$(empreinte_base)"
echo "$reference"

etape "3. Sauvegarde chiffrée"
sauvegarde="$(scripts/sauvegarder.sh)"
ls -l "$DOSSIER_SAUVEGARDES"

etape "4. Destruction, volumes compris"
docker compose down --volumes
if [[ -n "$(docker volume ls --quiet --filter "label=com.docker.compose.project=$COMPOSE_PROJECT_NAME")" ]]; then
  echec "un volume de données existe encore"
fi

etape "5. Redémarrage et restauration"
debut="$(maintenant_ms)"
# La base seule d'abord : l'application créerait sa table dans une base vide.
docker compose up --detach --wait db
[[ "$(base_sql "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")" == 0 ]] \
  || echec "la base neuve devrait être vide"
scripts/restaurer.sh "$sauvegarde"
docker compose up --detach --wait
curl -fsS "$url/sante" >/dev/null
duree_ms=$(($(maintenant_ms) - debut))

etape "6. Comparaison"
restauree="$(empreinte_base)"
echo "avant : $reference"
echo "après : $restauree"
[[ "$restauree" == "$reference" ]] || echec "les données restaurées diffèrent"
[[ "$(nombre_de_notes)" == 100 ]] || echec "100 notes attendues après restauration"
echo "OK : données identiques"

etape "7. Test inverse : les mauvaises sauvegardes sont refusées"
# --forcer partout : le refus doit venir de la sauvegarde, pas de la base non vide.
mauvaise="$travail/mauvaise.sql.gz.age"

cp -- "$sauvegarde" "$mauvaise"
cp -- "$sauvegarde.sha256" "$mauvaise.sha256"
abimer "$mauvaise"
doit_refuser "un octet modifié" 3 --forcer "$mauvaise"

refaire_empreinte "$mauvaise"
doit_refuser "un octet modifié, empreinte recalculée" 4 --forcer "$mauvaise"

cp -- "$sauvegarde" "$mauvaise"
truncate --size=-100 "$mauvaise"
refaire_empreinte "$mauvaise"
doit_refuser "fichier tronqué, empreinte recalculée" 4 --forcer "$mauvaise"

cp -- "$sauvegarde" "$mauvaise"
rm -f -- "$mauvaise.sha256"
doit_refuser "empreinte absente" 3 --forcer "$mauvaise"

age-keygen -o "$travail/cle-etrangere.txt" 2>/dev/null
AGE_CLE_PRIVEE="$travail/cle-etrangere.txt" \
  doit_refuser "mauvaise clé privée" 4 --forcer "$sauvegarde"

doit_refuser "base non vide sans --forcer" 5 "$sauvegarde"

etape "8. Contrôle du contrôle"
# Une seule note de plus doit changer l'empreinte : sinon, comparer ne prouve rien.
ajouter_note "Note de trop"
[[ "$(empreinte_base)" != "$reference" ]] || echec "l'empreinte ne voit pas une note ajoutée"
echo "OK : l'empreinte détecte une note ajoutée"
scripts/restaurer.sh --forcer "$sauvegarde"
[[ "$(empreinte_base)" == "$reference" ]] || echec "--forcer n'a pas rétabli les données"
echo "OK : --forcer rétablit exactement la sauvegarde"
ajouter_note "Note après restauration"
[[ "$(nombre_de_notes)" == 101 ]] || echec "l'application n'écrit plus après restauration"
echo "OK : l'application écrit dans la base restaurée"

etape "9. Conservation des 7 dernières sauvegardes"
for jour in 01 02 03 04 05 06 07 08; do
  touch "$DOSSIER_SAUVEGARDES/infra-lab-202001${jour}T000000Z.sql.gz.age"{,.sha256}
done
# Les sauvegardes sont datées à la seconde près.
sleep 1
nouvelle="$(scripts/sauvegarder.sh)"
restantes="$(find "$DOSSIER_SAUVEGARDES" -name '*.age' | wc -l)"
[[ "$restantes" == 7 && -f "$sauvegarde" && -f "$nouvelle" ]] \
  || echec "7 sauvegardes attendues, dont les deux vraies ; $restantes trouvées"
echo "OK : 7 sauvegardes conservées, les plus récentes"

duree="$((duree_ms / 1000)),$(printf '%03d' $((duree_ms % 1000))) s"
printf '\nRÉUSSI : 100 notes restaurées à l'\''identique, service rétabli en %s.\n' "$duree"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  echo "**Restauration réussie** : 100 notes identiques, service rétabli en $duree. Les 6 mauvaises restaurations ont été refusées." >>"$GITHUB_STEP_SUMMARY"
fi
