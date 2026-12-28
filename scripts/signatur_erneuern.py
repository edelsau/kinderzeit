#!/usr/bin/env python3
"""Sorgt für eine frische Signatur bei jedem Bau (App Store Connect API).
1. Läuft das Entwickler-Zertifikat zum Schlüssel CERT_KEY in weniger als 200 Tagen ab, wird ein neues angelegt.
   Das alte wird NICHT widerrufen, damit bereits installierte Fassungen weiterlaufen.
2. Die Entwicklungsprofile der Kinderzeit-App werden gelöscht; fetch-signing-files --create legt sie danach neu an
   (wieder ein Jahr gültig). Installierte Apps tragen ihr Profil in sich und sind davon nicht betroffen.
Umgebungsvariablen: ASC_KEY_ID, ASC_ISSUER_ID, CERT_KEY"""
import base64, json, os, sys, time, urllib.request, urllib.error
from datetime import datetime, timezone
import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.x509.oid import NameOID

APPS = {"de.agroaktiv.kinderzeit", "de.agroaktiv.kinderzeit.monitor", "de.agroaktiv.kinderzeit.anzeige"}
MINDEST_TAGE = 200
key_id, issuer = os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"]
asc = open(os.path.expanduser("~/.appstoreconnect/private_keys/AuthKey_%s.p8" % key_id)).read()
tok = jwt.encode({"iss": issuer, "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                 asc, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})


def api(methode, pfad, daten=None):
    r = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + pfad, method=methode,
                               data=json.dumps(daten).encode() if daten else None,
                               headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=30) as a:
            roh = a.read()
    except urllib.error.HTTPError as e:
        sys.exit("%s %s: %s %s" % (methode, pfad.split("?")[0], e.code, e.read()[:400].decode("utf-8", "replace")))
    return json.loads(roh) if roh else {}


def oeffentlich(schluessel):
    return schluessel.public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)


privat = serialization.load_pem_private_key((os.environ["CERT_KEY"].strip() + "\n").encode(), None)
jetzt, rest = datetime.now(timezone.utc), []
for z in api("GET", "certificates?limit=200")["data"]:
    if z["attributes"]["certificateType"] not in ("IOS_DEVELOPMENT", "DEVELOPMENT"):
        continue
    zert = x509.load_der_x509_certificate(base64.b64decode(z["attributes"]["certificateContent"]))
    if oeffentlich(zert.public_key()) == oeffentlich(privat.public_key()):
        rest.append((datetime.fromisoformat(z["attributes"]["expirationDate"].replace("Z", "+00:00")) - jetzt).days)
print("Zertifikat: noch", max(rest) if rest else 0, "Tage gültig")
if not rest or max(rest) < MINDEST_TAGE:
    csr = x509.CertificateSigningRequestBuilder().subject_name(
        x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Kinderzeit")])).sign(privat, hashes.SHA256())
    api("POST", "certificates", {"data": {"type": "certificates", "attributes": {
        "certificateType": "IOS_DEVELOPMENT", "csrContent": csr.public_bytes(serialization.Encoding.PEM).decode()}}})
    print("Zertifikat: neues angelegt")

# Kennung der Anzeige-Erweiterung (Restzeit) anlegen, falls es sie noch nicht gibt
ANZEIGE = "de.agroaktiv.kinderzeit.anzeige"
if not any(b["attributes"]["identifier"] == ANZEIGE for b in
           api("GET", "bundleIds?limit=200&filter%5Bidentifier%5D=" + ANZEIGE)["data"]):
    api("POST", "bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": ANZEIGE, "name": "Kinderzeit Anzeige", "platform": "IOS"}}})
    print("Kennung angelegt:", ANZEIGE)

# Push für die Haupt-App einschalten (nötig für aps-environment), falls noch nicht geschehen
for b in api("GET", "bundleIds?limit=200&filter%5Bidentifier%5D=de.agroaktiv.kinderzeit")["data"]:
    if b["attributes"]["identifier"] != "de.agroaktiv.kinderzeit":
        continue
    hat = {c["attributes"]["capabilityType"] for c in api("GET", "bundleIds/%s/bundleIdCapabilities" % b["id"])["data"]}
    if "PUSH_NOTIFICATIONS" not in hat:
        api("POST", "bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities",
            "attributes": {"capabilityType": "PUSH_NOTIFICATIONS"},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": b["id"]}}}}})
        print("Push für die App eingeschaltet")

antwort = api("GET", "profiles?limit=200&include=bundleId&filter%5BprofileType%5D=IOS_APP_DEVELOPMENT")
kennung = {i["id"]: i["attributes"]["identifier"] for i in antwort.get("included", []) if i["type"] == "bundleIds"}
for p in antwort["data"]:
    b = kennung.get(((p["relationships"].get("bundleId") or {}).get("data") or {}).get("id"))
    if b in APPS:
        api("DELETE", "profiles/" + p["id"])
        print("Profil gelöscht, wird neu angelegt:", b)
