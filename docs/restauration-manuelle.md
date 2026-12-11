# Ma restauration à la main

La CI rejoue la restauration toute seule. J'ai voulu la faire moi-même, le 11 décembre 2026, sur une machine GitHub Codespaces.

J'ai écrit trois notes, sauvegardé la base, puis tout supprimé avec `docker compose down --volumes`.

| Étape | Résultat |
|---|---|
| Sauvegarde abîmée exprès | Refusée : l'empreinte ne correspond pas |
| Vraie sauvegarde | Base restaurée en 0,3 seconde |
| Service complet | Revenu en moins de 30 secondes, images Docker déjà téléchargées |
| Contrôle | Mes trois notes, avec les mêmes dates |

## Par rapport à Veeam

C'est plus rapide et plus simple, mais la comparaison a ses limites : je restaure une base de trois lignes, pas une VM entière. Si le serveur est perdu, il faut d'abord le reconstruire avec Ansible et Docker.
