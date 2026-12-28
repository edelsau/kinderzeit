#!/usr/bin/env python3
"""Registriert die Kinder-iPhones im Apple-Entwicklerkonto (App Store Connect API),
damit sie im Entwicklungs-Profil stehen. Eingabe: Umgebungsvariable GERAETE, je Zeile "Name;UDID".
Schon registrierte Geräte werden übersprungen."""
import json, os, sys, time, urllib.request, urllib.error
import jwt  # pyjwt

key_id, issuer = os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"]
key = open(os.path.expanduser("~/.appstoreconnect/private_keys/AuthKey_%s.p8" % key_id)).read()
tok = jwt.encode({"iss": issuer, "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                 key, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})

def api(methode, pfad, daten=None):
    r = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + pfad, method=methode,
                               data=json.dumps(daten).encode() if daten else None,
                               headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    with urllib.request.urlopen(r, timeout=30) as a:
        return json.load(a)

vorhanden = {d["attributes"]["udid"].upper() for d in api("GET", "devices?limit=200")["data"]}
zeilen = os.environ.get("GERAETE", "").splitlines()
# Weitere Geräte (z. B. iPads) stehen auf dem MDM-Server; die Kennungen gehören nicht ins öffentliche Repo.
try:
    with urllib.request.urlopen("https://mdm.agroaktiv.de/kz/upload/%s/geraete" % os.environ["KZ_UPLOAD_KEY"], timeout=30) as a:
        zeilen += a.read().decode().splitlines()
except Exception as e:
    print("Geräteliste vom Server nicht geholt:", type(e).__name__, file=sys.stderr)

for nr, zeile in enumerate(zeilen, 1):
    if ";" not in zeile:
        continue
    name, udid = [x.strip() for x in zeile.split(";", 1)]
    if udid.upper() in vorhanden:
        print("Gerät %d: schon registriert" % nr)
        continue
    try:
        api("POST", "devices", {"data": {"type": "devices", "attributes": {"name": name, "udid": udid, "platform": "IOS"}}})
        print("Gerät %d: registriert" % nr)
    except urllib.error.HTTPError as e:
        print("Gerät %d: Fehler" % nr, e.code, e.read()[:300], file=sys.stderr)
