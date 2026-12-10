"""Bloc-notes de démonstration : affiche et ajoute des notes dans PostgreSQL."""

import html
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

import psycopg

SCHEMA = """CREATE TABLE IF NOT EXISTS notes (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    texte text NOT NULL,
    cree_le timestamptz NOT NULL DEFAULT now())"""
PAGE = """<!doctype html>
<html lang="fr"><meta charset="utf-8"><title>Notes</title>
<h1>Notes</h1>
<form method="post" action="/notes">
<label>Nouvelle note <input name="texte" maxlength="500" required></label>
<button>Ajouter</button></form>
<ul>{}</ul></html>
"""


def connexion():
    # Hôte, base, compte et mot de passe viennent des variables PGHOST, PGUSER…
    return psycopg.connect(connect_timeout=3)


class Notes(BaseHTTPRequestHandler):
    def repondre(self, code, corps="", type_="text/plain", **entetes):
        donnees = corps.encode()
        self.send_response(code)
        self.send_header("Content-Type", f"{type_}; charset=utf-8")
        self.send_header("Content-Length", str(len(donnees)))
        for nom, valeur in entetes.items():
            self.send_header(nom, valeur)
        self.end_headers()
        self.wfile.write(donnees)

    def do_GET(self):
        if self.path not in ("/", "/sante"):
            return self.repondre(404, "Page inconnue\n")
        try:
            with connexion() as base:
                notes = base.execute(
                    "SELECT texte FROM notes ORDER BY id DESC LIMIT 50").fetchall()
        except psycopg.Error:
            return self.repondre(503, "Base de données indisponible\n")
        if self.path == "/sante":
            return self.repondre(200, "ok\n")
        lignes = "".join(f"<li>{html.escape(texte)}</li>" for (texte,) in notes)
        self.repondre(200, PAGE.format(lignes), "text/html")

    def do_POST(self):
        taille = self.headers.get("Content-Length", "")
        if self.path != "/notes":
            return self.repondre(404, "Page inconnue\n")
        if not taille.isdecimal() or int(taille) > 10_000:
            return self.repondre(400, "Requête invalide\n")
        champs = parse_qs(self.rfile.read(int(taille)).decode(errors="replace"))
        texte = champs.get("texte", [""])[0].replace("\0", "").strip()
        if not 0 < len(texte) <= 500:
            return self.repondre(400, "La note doit faire de 1 à 500 caractères\n")
        try:
            with connexion() as base:
                base.execute("INSERT INTO notes (texte) VALUES (%s)", (texte,))
        except psycopg.Error:
            return self.repondre(503, "Base de données indisponible\n")
        self.repondre(303, Location="/")


if __name__ == "__main__":
    with connexion() as base_initiale:
        base_initiale.execute(SCHEMA)
    ThreadingHTTPServer(("0.0.0.0", 8000), Notes).serve_forever()
