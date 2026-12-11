# infra-lab

[![CI](https://github.com/eliashadjabeh-perso/infra-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/eliashadjabeh-perso/infra-lab/actions/workflows/ci.yml)

Mon laboratoire Linux : un serveur durci avec Ansible, une application sous Docker et des sauvegardes chiffrées.
À chaque modification, la base est détruite puis restaurée, pour vérifier que rien ne se perd.

> **In English.** My Linux lab: a server hardened with Ansible, a small app on Docker, encrypted backups.
> On every change, CI backs up the database, destroys it, restores it and compares the data.
> It also checks that damaged backups are rejected and that a second Ansible run changes nothing.
> No real data, no real server: every test runs on disposable GitHub Actions machines.
> This is a lab, not a production system; its limits are listed below.

## Pourquoi ce projet

J'ai vu une VM planter définitivement après des coupures de courant à répétition. On avait un snapshot : il était corrompu. Ce qui nous a sauvés, c'est une sauvegarde Veeam, sur un réseau séparé protégé par un onduleur.

J'ai aussi mené, en poste, un test de reprise après sinistre sur une infrastructure de quatre ESXi, avec un PRA documenté.

J'en garde une idée simple : **une sauvegarde compte quand on l'a restaurée.** Ici, je l'applique à Linux et je l'automatise. La CI va jusqu'à abîmer des sauvegardes exprès, comme mon snapshot, pour vérifier qu'elles sont refusées.

## Ce que ça prouve

| Compétence | Où regarder | Test rejoué par la CI |
|---|---|---|
| Sauvegardes chiffrées, restauration | [scripts/](scripts/) | 100 notes sauvegardées, tout est détruit, puis restauré à l'identique ; 6 mauvaises restaurations refusées |
| Durcissement Linux, Ansible | [ansible/](ansible/) | Playbook appliqué deux fois : la deuxième ne change rien (`changed=0`), puis l'état réel est contrôlé |
| Docker, Caddy, PostgreSQL | [compose.yaml](compose.yaml) | Les trois conteneurs démarrent et répondent |
| CI/CD | [ci.yml](.github/workflows/ci.yml) | Quatre tâches : qualité, secrets, durcissement, restauration |

## Le schéma

```mermaid
flowchart LR
    V([Navigateur]) -->|localhost:8080| C[Caddy]
    subgraph Docker
        C -->|réseau web| A[Application Python]
        A -->|réseau fermé| P[(PostgreSQL)]
    end
    P -->|pg_dump, gzip, age| S[/Sauvegarde chiffrée/]
    S -.->|restauration testée| P
```

## L'essayer

Sur un Ubuntu 24.04 vierge, en trois commandes :

```bash
sudo apt-get update && sudo apt-get install -y git curl age docker.io docker-buildx docker-compose-v2
git clone https://github.com/eliashadjabeh-perso/infra-lab.git && cd infra-lab
sudo ./scripts/tester-restauration.sh
```

Le test crée ses propres secrets et conteneurs, puis efface ses conteneurs et ses données.

## Mes choix

- **Tout vérifier avant d'écrire.** La sauvegarde est lue en entier avant de toucher à la base, puis tout passe dans une seule transaction. Une sauvegarde abîmée ne détruit rien.
- **Chiffrer sans pouvoir relire.** Le serveur n'a que la clé publique. S'il est compromis, les anciennes sauvegardes restent illisibles.
- **Contrôler l'état réel.** Après Ansible, la CI interroge `sshd`, `ufw` et `auditd` au lieu de croire les fichiers de configuration.

Par rapport à Veeam, qui sauvegarde des VM entières, je ne sauvegarde ici que la base : c'est léger et ça se restaure n'importe où, mais il faut reconstruire le serveur à côté. C'est le rôle d'Ansible et de Docker Compose.

Le détail est dans [docs/architecture.md](docs/architecture.md).

## Les limites

- C'est un laboratoire : il n'a jamais servi de vrais utilisateurs.
- Pas de copie hors du serveur. C'est pourtant une sauvegarde sur un réseau séparé qui nous avait sauvés : ce serait mon premier ajout en production.
- Pas de planification ni d'alerte : la sauvegarde se lance à la main.
- Un seul serveur, sans haute disponibilité, en HTTP sur localhost.
- La CI teste le durcissement et Docker sur deux machines différentes.

Projet conçu par Elias Hadjab, développé avec l'aide de Claude Code. Licence [MIT](LICENSE).
