# Architecture

## Les conteneurs

```mermaid
flowchart TB
    V([Navigateur]) -->|127.0.0.1:8080| C
    subgraph web [Réseau web]
        C[Caddy<br>reverse proxy]
    end
    subgraph donnees [Réseau donnees, sans accès à Internet]
        P[(PostgreSQL)]
    end
    C --> A[Application<br>sur les deux réseaux]
    A --> P
    P --> D[(Volume<br>donnees-postgres)]
```

| Choix | Raison |
|---|---|
| Deux réseaux | Si Caddy est compromis, il ne peut pas joindre PostgreSQL. Le réseau de la base n'a pas d'accès à Internet. |
| Port publié sur 127.0.0.1 | Docker écrit ses propres règles de pare-feu et contourne ufw. Publié sans adresse, le port serait ouvert à tous malgré ufw. |
| Conteneurs sans root | Un attaquant qui prend l'application n'a que les droits d'un compte sans privilège. |
| `cap_drop: ALL`, `no-new-privileges` | Retire les pouvoirs que les conteneurs n'utilisent pas. Caddy garde `NET_BIND_SERVICE`, inscrit dans son binaire. |
| Système de fichiers en lecture seule | Caddy et l'application n'ont rien à écrire sur disque. |
| Healthcheck de PostgreSQL par TCP | Pendant son initialisation, PostgreSQL répond déjà sur son socket local. Le tester par là donnerait un faux « prêt ». |

## La sauvegarde

```mermaid
flowchart LR
    P[(PostgreSQL)] --> D[pg_dump] --> G[gzip] --> E[age<br>clé publique] --> F[/fichier .age/]
    F --> H[SHA-256]
    F --> R[7 dernières gardées]
```

- **Rien en clair sur le disque** : les trois commandes s'enchaînent en mémoire.
- **Nom provisoire** : le fichier n'a son vrai nom qu'une fois terminé. Une sauvegarde interrompue ne peut pas passer pour une bonne.
- **Rotation en dernier** : les vieilles sauvegardes ne sont effacées qu'après une réussite.

## La restauration

| Étape | Contrôle | En cas d'échec |
|---|---|---|
| 1 | L'empreinte SHA-256 correspond | code 3 |
| 2 | Le fichier se déchiffre en entier, jusqu'à la dernière ligne de `pg_dump` | code 4 |
| 3 | La base est vide, ou `--forcer` est donné | code 5 |
| 4 | Tout se restaure dans une seule transaction | la base reste comme avant |

**Pourquoi l'étape 2, alors qu'il y a déjà une empreinte ?** age déchiffre par blocs. Sur un fichier abîmé, il envoie les premiers blocs, puis s'arrête en erreur. `psql` ne verrait qu'une fin de fichier normale et validerait une moitié de base. D'où la lecture complète à blanc.

**À quoi sert l'empreinte, alors ?** À repérer vite un fichier abîmé pendant une copie, sans avoir besoin de la clé privée. Elle ne protège pas d'un attaquant : il pourrait la recalculer.

## Le durcissement

| Réglage | Raison |
|---|---|
| SSH par clé seulement, sans root | Supprime les attaques par mot de passe. |
| Tunnels SSH interdits | Une clé volée ne sert pas à rebondir vers les services internes. En échange, plus de tunnel pour dépanner. |
| Fichier `00-durcissement.conf` | `sshd` garde la première valeur lue. Le préfixe `00` passe avant `50-cloud-init.conf`, qui réactive souvent les mots de passe sur les VPS. |
| `sshd -t` avant de recharger | Une erreur de syntaxe couperait l'accès au serveur. |
| Vérification de la clé d'abord | Le playbook refuse de couper les mots de passe si le compte n'a pas de clé. |
| Port SSH autorisé avant d'activer ufw | Sinon le pare-feu couperait la connexion d'Ansible. |
| fail2ban | Bloque 24 heures une adresse après 5 échecs en 10 minutes. |
| auditd | Garde une trace de toute modification des comptes, de sudo et de SSH. |
| Mises à jour de sécurité automatiques | Sans redémarrage automatique, qui reste une décision humaine. |

## Ce qu'il faudrait pour la production

1. Copier les sauvegardes hors site, sur un stockage où le serveur ne peut pas effacer.
2. Les planifier et recevoir une alerte quand l'une d'elles manque.
3. Garder la clé privée hors du serveur, en deux exemplaires.
4. Donner à l'application un compte PostgreSQL limité : ici, elle est propriétaire de la base et superutilisateur.
5. Signer les sauvegardes : age garantit qu'elles n'ont pas été modifiées, pas qui les a créées.
6. Mettre un nom de domaine et HTTPS.
