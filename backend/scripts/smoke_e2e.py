"""Test de fumée de bout en bout, contre des serveurs réellement lancés.

    python -m scripts.smoke_e2e --base http://127.0.0.1:3000 --admin admin:MOTDEPASSE \
        --annotator annotateur:MDP --validator validateur:MDP

Parcours : appareil → fiche locuteur → consentement → envoi WAV (et renvoi idempotent)
→ annotation → validation → contrôle de conformité → export ZIP → API partenaire.
Crée de vraies données dans la base ciblée : à n'utiliser que sur un environnement de test/démo.
"""
import argparse
import io
import json
import sys
import uuid
import zipfile

import httpx

from app.audio import make_test_wav


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://127.0.0.1:3000")
    ap.add_argument("--admin", required=True)
    ap.add_argument("--annotator", required=True)
    ap.add_argument("--validator", required=True)
    a = ap.parse_args()
    api = a.base.rstrip("/") + "/api/v1"
    c = httpx.Client(timeout=30)
    ok = lambda msg: print("  OK ", msg)  # noqa: E731

    def login(cred: str) -> dict:
        u, p = cred.split(":", 1)
        r = c.post(f"{api}/auth/login", json={"username": u, "password": p})
        r.raise_for_status()
        return {"Authorization": "Bearer " + r.json()["token"]}

    langs = c.get(f"{api}/languages").json()
    ok(f"langues : {[l['iso_code'] for l in langs]}")
    dev = c.post(f"{api}/auth/device", json={"device_label": "smoke"}).json()
    h = {"Authorization": "Bearer " + dev["token"]}
    c.put(f"{api}/me/speaker", json={"gender": "M", "age_band": "18-29", "region": "Kindia",
                                      "mother_language": "sus"}, headers=h).raise_for_status()
    doc = c.get(f"{api}/consent/current").json()
    consent = c.post(f"{api}/consents", json={"document_version": doc["version"], "uses": ["research", "products"],
                                              "adult_confirmed": True, "client": "smoke"}, headers=h).json()
    ok(f"consentement {consent['id']} (code de retrait reçu : {bool(consent['withdrawal_code'])})")
    prompt = next(p for p in c.get(f"{api}/prompts?kind=sentence").json() if p["intent"] == "CONSULTATION_SOLDE")
    rid = str(uuid.uuid4())
    wav = make_test_wav(3.5, freq=180 + uuid.UUID(rid).int % 200)
    meta = {"id": rid, "language": "sus", "consent_id": consent["id"], "mode": "guided", "prompt_id": prompt["id"]}
    r1 = c.post(f"{api}/recordings", data={"metadata": json.dumps(meta)}, files={"audio": ("a.wav", wav, "audio/wav")}, headers=h)
    assert r1.status_code == 201, r1.text
    r2 = c.post(f"{api}/recordings", data={"metadata": json.dumps(meta)}, files={"audio": ("a.wav", wav, "audio/wav")}, headers=h)
    assert r2.status_code == 200 and r2.json()["duplicate"], r2.text
    ok(f"envoi {r1.json()['code']} ({r1.json()['duration_s']} s) puis renvoi sans doublon")

    ann, val, adm = login(a.annotator), login(a.validator), login(a.admin)
    r = c.post(f"{api}/recordings/{rid}/annotations", headers=ann, json={
        "transcription": "N wama n ma kobiri lima.", "translation_fr": "Je veux consulter mon solde.",
        "intent": "CONSULTATION_SOLDE"})
    assert r.status_code == 201, r.text
    assert c.post(f"{api}/recordings/{rid}/validations", headers=ann, json={"decision": "approve"}).status_code == 403
    r = c.post(f"{api}/recordings/{rid}/validations", headers=val, json={"decision": "approve"})
    assert r.status_code == 200 and r.json()["status"] == "validated", r.text
    ok("annotation puis validation par une autre personne (l'annotateur ne peut pas valider)")

    rep = c.post(f"{api}/admin/exports/check", headers=adm, json={"purpose": "research"}).json()
    ok(f"conformité : {rep['included']} inclus, {rep['excluded']} exclus, conforme={rep['conforme']}")
    exp = c.post(f"{api}/admin/exports", headers=adm, json={"purpose": "research"})
    assert exp.status_code == 200, exp.text
    z = zipfile.ZipFile(io.BytesIO(c.get(f"{api}/admin/exports/{exp.json()['id']}/download", headers=adm).content))
    wavs = [n for n in z.namelist() if n.endswith(".wav")]
    ok(f"archive : donnees.csv + {len(wavs)} WAV + rapport_conformite.json ({'rapport_conformite.json' in z.namelist()})")

    key = c.post(f"{api}/admin/partner-keys", headers=adm, json={"label": "smoke"}).json()["api_key"]
    p = c.get(f"{api}/partner/v1/intents/CONSULTATION_SOLDE/expressions?lang=sus", headers={"X-API-Key": key}).json()
    ok(f"API partenaire : {p['count']} expression(s) validée(s) pour CONSULTATION_SOLDE en soussou")
    print("Parcours complet : SUCCÈS")
    return 0


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
