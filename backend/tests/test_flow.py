"""Parcours complet du MVP : langue → consentement → enregistrement → synchronisation idempotente
→ annotation → validation (indépendante) → export conforme → API partenaire → retrait."""
import csv
import io
import json
import re
import uuid
import zipfile

from app.audio import make_test_wav

from .conftest import auth


def _staff(client, username, password):
    r = client.post("/api/v1/auth/login", json={"username": username, "password": password})
    assert r.status_code == 200, r.text
    return r.json()["token"]


def _contributor(client, uses=("research", "products")):
    tok = client.post("/api/v1/auth/device", json={"device_label": "test"}).json()["token"]
    r = client.put("/api/v1/me/speaker", json={"gender": "F", "age_band": "30-49", "region": "Labé",
                                               "mother_language": "fuf"}, headers=auth(tok))
    assert r.status_code == 200, r.text
    doc = client.get("/api/v1/consent/current").json()
    r = client.post("/api/v1/consents", json={"document_version": doc["version"], "uses": list(uses),
                                              "adult_confirmed": True}, headers=auth(tok))
    assert r.status_code == 201, r.text
    return tok, r.json()


def _upload(client, tok, consent_id, wav, rec_id=None, prompt_id=None, transcription=None, lang="fuf"):
    meta = {"id": str(rec_id or uuid.uuid4()), "language": lang, "consent_id": consent_id, "mode": "guided",
            "prompt_id": prompt_id, "transcription": transcription}
    return client.post("/api/v1/recordings", data={"metadata": json.dumps(meta)},
                       files={"audio": ("a.wav", wav, "audio/wav")}, headers=auth(tok))


def test_catalog(client):
    langs = client.get("/api/v1/languages").json()
    assert {l["iso_code"] for l in langs} >= {"fuf", "sus", "emk"}
    assert any(p["intent"] == "ACHAT_PASS_INTERNET" for p in client.get("/api/v1/prompts").json())


def test_consent_requires_adult(client):
    tok = client.post("/api/v1/auth/device", json={}).json()["token"]
    client.put("/api/v1/me/speaker", json={}, headers=auth(tok))
    r = client.post("/api/v1/consents", json={"document_version": "1.1", "uses": ["research"],
                                              "adult_confirmed": False}, headers=auth(tok))
    assert r.status_code == 422


def test_full_mvp_flow(client):
    admin = _staff(client, "admin", "admin-test-password")
    for name, roles in (("ann1", ["annotator"]), ("val1", ["validator"]), ("both1", ["annotator", "validator"])):
        r = client.post("/api/v1/admin/staff", json={"username": name, "password": "motdepasse-solide",
                                                     "roles": roles}, headers=auth(admin))
        assert r.status_code == 201, r.text
    ann = _staff(client, "ann1", "motdepasse-solide")
    val = _staff(client, "val1", "motdepasse-solide")
    both = _staff(client, "both1", "motdepasse-solide")

    tok, consent = _contributor(client)
    code = consent["withdrawal_code"]
    prompt = next(p for p in client.get("/api/v1/prompts").json() if p["intent"] == "ACHAT_PASS_INTERNET")

    # Contrôles audio côté serveur
    assert _upload(client, tok, consent["id"], make_test_wav(1.0)).status_code == 422
    assert _upload(client, tok, consent["id"], make_test_wav(3.0, rate=44100)).status_code == 422

    # Envoi puis renvoi (coupure réseau simulée) : pas de doublon
    rec_id = uuid.uuid4()
    wav = make_test_wav(4.0, freq=240)
    r1 = _upload(client, tok, consent["id"], wav, rec_id=rec_id, prompt_id=prompt["id"])
    assert r1.status_code == 201, r1.text
    assert r1.json()["status"] == "pending_annotation"
    assert r1.json()["duration_s"] == 4.0
    r2 = _upload(client, tok, consent["id"], wav, rec_id=rec_id, prompt_id=prompt["id"])
    assert r2.status_code == 200 and r2.json()["duplicate"] is True
    # Même audio sous un autre identifiant : refusé
    assert _upload(client, tok, consent["id"], wav).status_code == 409
    assert len(client.get("/api/v1/me/recordings", headers=auth(tok)).json()) == 1

    # Le contributeur n'a pas accès aux files de travail
    assert client.get("/api/v1/review/queue?stage=annotation", headers=auth(tok)).status_code == 403
    # Récompense en attente uniquement
    rw = client.get("/api/v1/me/rewards", headers=auth(tok)).json()
    assert rw["xp_confirmed"] == 0 and rw["xp_pending"] > 0

    # Validation impossible avant annotation
    assert client.post(f"/api/v1/recordings/{rec_id}/validations", json={"decision": "approve"},
                       headers=auth(val)).status_code == 409

    queue = client.get("/api/v1/review/queue?stage=annotation&language=fuf", headers=auth(ann)).json()
    assert str(rec_id) in [q["id"] for q in queue]
    r = client.post(f"/api/v1/recordings/{rec_id}/annotations", headers=auth(both), json={
        "transcription": "Mi yidi soodude pass internet 2 Go.", "translation_fr": "Je veux acheter un pass Internet de 2 Go.",
        "intent": "ACHAT_PASS_INTERNET", "params": {"volume": "2Go"}})
    assert r.status_code == 201 and r.json()["status"] == "annotated"

    # Personne ne valide sa propre annotation
    assert client.post(f"/api/v1/recordings/{rec_id}/validations", json={"decision": "approve"},
                       headers=auth(both)).status_code == 403
    # Rôle annotateur seul : pas de validation
    assert client.post(f"/api/v1/recordings/{rec_id}/validations", json={"decision": "approve"},
                       headers=auth(ann)).status_code == 403
    # Rejet sans motif refusé
    assert client.post(f"/api/v1/recordings/{rec_id}/validations", json={"decision": "reject_audio"},
                       headers=auth(val)).status_code == 422
    r = client.post(f"/api/v1/recordings/{rec_id}/validations", json={"decision": "approve"}, headers=auth(val))
    assert r.status_code == 200 and r.json()["status"] == "validated"
    rw = client.get("/api/v1/me/rewards", headers=auth(tok)).json()
    assert rw["xp_confirmed"] > 0 and rw["xp_pending"] == 0

    phrase = {"language": "fuf", "text": "Mi yidi soodude pass internet 2 Go. " * 2}
    route = "/api/v1/review/compose"
    assert client.post(route, json=phrase, headers=auth(tok)).status_code == 403
    preview = client.post(route, json=phrase, headers=auth(val))
    assert preview.status_code == 200 and preview.content.startswith(b"RIFF")
    assert preview.headers["x-echo-segments"] == "2"
    assert client.post(route, json={**phrase, "text": "absent"}, headers=auth(val)).status_code == 404

    # Contrôle de conformité puis export
    rep = client.post("/api/v1/admin/exports/check", json={"purpose": "research"}, headers=auth(admin)).json()
    assert rep["conforme"] and rep["included"] >= 1
    assert client.post("/api/v1/admin/exports", json={}, headers=auth(val)).status_code == 403
    exp = client.post("/api/v1/admin/exports", json={"purpose": "research"}, headers=auth(admin))
    assert exp.status_code == 200, exp.text
    z = client.get(f"/api/v1/admin/exports/{exp.json()['id']}/download", headers=auth(admin))
    zf = zipfile.ZipFile(io.BytesIO(z.content))
    reader = csv.DictReader(io.StringIO(zf.read("donnees.csv").decode("utf-8-sig")))
    # Schéma officiel : exactement ces colonnes, dans cet ordre
    assert reader.fieldnames == ["id_son", "fichier", "phrase_fr", "debut_s", "fin_s", "locuteur", "genre", "âge",
                                 "région", "statut"]
    rows = list(reader)
    meta = {m["id_son"]: m for m in csv.DictReader(io.StringIO(zf.read("metadonnees.csv").decode("utf-8-sig")))}
    row = next(r for r in rows if meta[r["id_son"]]["transcription_locale"].startswith("Mi yidi"))
    assert meta[row["id_son"]]["langue"] == "fuf" and meta[row["id_son"]]["intention"] == "ACHAT_PASS_INTERNET"
    assert row["genre"] == "F" and row["région"] == "Labé" and row["âge"] == "30–49" and row["statut"] == "validé"
    assert row["fichier"] == f"audios/{row['id_son']}.wav" and row["phrase_fr"]
    assert len(row["debut_s"].split(".")[1]) == 2 and float(row["debut_s"]) < float(row["fin_s"])
    assert zf.read(row["fichier"]) == wav
    links = [json.loads(line) for line in zf.read("traductions.jsonl").splitlines()]
    assert any(link["id_son"] == row["id_son"] and link["transcription_locale"].startswith("Mi yidi") for link in links)
    assert not any("consent" in n and n.endswith(".pdf") for n in zf.namelist())
    # Format officiel : identifiants E + 6 chiffres et L + 4 chiffres, UTF-8 avec BOM pour Excel, copie .xlsx
    assert zf.read("donnees.csv").startswith(b"\xef\xbb\xbfid_son,fichier,")
    assert all(re.fullmatch(r"E\d{6}", r["id_son"]) and re.fullmatch(r"L\d{4}", r["locuteur"]) for r in rows)
    assert {"donnees.xlsx", "metadonnees.xlsx"} <= set(zf.namelist())
    sheet = zipfile.ZipFile(io.BytesIO(zf.read("donnees.xlsx"))).read("xl/worksheets/sheet1.xml").decode()
    assert row["id_son"] in sheet and "<t>région</t>" in sheet

    # API partenaire
    key = client.post("/api/v1/admin/partner-keys", json={"label": "Opérateur télécom (démo)"},
                      headers=auth(admin)).json()["api_key"]
    assert client.get("/api/v1/partner/v1/intents/ACHAT_PASS_INTERNET/expressions?lang=fuf").status_code == 401
    p = client.get("/api/v1/partner/v1/intents/ACHAT_PASS_INTERNET/expressions?lang=fuf",
                   headers={"X-API-Key": key}).json()
    assert p["count"] >= 1 and p["expressions"][0]["text"].startswith("Mi yidi")
    assert "speaker" not in json.dumps(p)

    # Retrait du consentement
    assert client.post(f"/api/v1/consents/{consent['id']}/withdraw",
                       json={"withdrawal_code": "0000-0000-0000"}).status_code == 403
    w = client.post(f"/api/v1/consents/{consent['id']}/withdraw", json={"withdrawal_code": code})
    assert w.status_code == 200 and w.json()["recordings_withdrawn"] == 1
    assert client.get(f"/api/v1/recordings/{rec_id}/audio", headers=auth(admin)).status_code == 404
    p = client.get("/api/v1/partner/v1/intents/ACHAT_PASS_INTERNET/expressions?lang=fuf",
                   headers={"X-API-Key": key}).json()
    assert all(not e["text"] or not e["text"].startswith("Mi yidi") for e in p["expressions"])
    assert client.post(route, json=phrase, headers=auth(val)).status_code == 404
    # Plus d'upload avec un consentement retiré
    assert _upload(client, tok, consent["id"], make_test_wav(3.0, freq=300)).status_code == 403


def test_consent_scope_filters_export(client):
    """Un consentement limité à l'éducation n'apparaît pas dans un export « research »."""
    admin = _staff(client, "admin", "admin-test-password")
    tok, consent = _contributor(client, uses=("education",))
    rid = uuid.uuid4()
    up = _upload(client, tok, consent["id"], make_test_wav(3.0, freq=330), rec_id=rid, transcription="Jam waali")
    assert up.status_code == 201 and re.fullmatch(r"E\d{6}", up.json()["code"])
    val = _staff(client, "val1", "motdepasse-solide")
    assert client.post(f"/api/v1/recordings/{rid}/validations", json={"decision": "approve"},
                       headers=auth(val)).status_code == 200
    rep = client.post("/api/v1/admin/exports/check", json={"purpose": "research"}, headers=auth(admin)).json()
    codes = [e["id_son"] for e in rep["excluded_details"]]
    assert up.json()["code"] in codes


def test_contributor_listens_redoes_and_deletes_own_recordings(client):
    """Onglet « Moi » : réécouter, refaire (remplacement) et supprimer ses propres voix."""
    tok, consent = _contributor(client)
    other, other_consent = _contributor(client)
    prompt = client.get("/api/v1/prompts").json()[0]
    first = _upload(client, tok, consent["id"], make_test_wav(3.0, freq=311), prompt_id=prompt["id"]).json()
    assert first["prompt_id"] == prompt["id"]
    assert client.get(f"/api/v1/recordings/{first['id']}/audio", headers=auth(tok)).status_code == 200
    # Personne d'autre ne peut l'écouter, la remplacer ni la supprimer
    assert client.get(f"/api/v1/recordings/{first['id']}/audio", headers=auth(other)).status_code == 403
    meta = {"id": str(uuid.uuid4()), "language": "fuf", "consent_id": other_consent["id"], "replaces": first["id"]}
    r = client.post("/api/v1/recordings", data={"metadata": json.dumps(meta)},
                    files={"audio": ("a.wav", make_test_wav(3.0, freq=333), "audio/wav")}, headers=auth(other))
    assert r.status_code == 403
    assert client.delete(f"/api/v1/me/recordings/{first['id']}", headers=auth(other)).status_code == 404

    # Refaire : la nouvelle version remplace l'ancienne, effacée du serveur
    meta = {"id": str(uuid.uuid4()), "language": "fuf", "consent_id": consent["id"], "prompt_id": prompt["id"],
            "replaces": first["id"]}
    r = client.post("/api/v1/recordings", data={"metadata": json.dumps(meta)},
                    files={"audio": ("a.wav", make_test_wav(3.0, freq=322), "audio/wav")}, headers=auth(tok))
    assert r.status_code == 201, r.text
    second = r.json()
    mine = client.get("/api/v1/me/recordings", headers=auth(tok)).json()
    assert [m["id"] for m in mine] == [second["id"]]
    assert client.get(f"/api/v1/recordings/{first['id']}/audio", headers=auth(tok)).status_code == 404
    assert client.get("/api/v1/me/rewards", headers=auth(tok)).json()["xp_pending"] > 0  # seule la nouvelle compte

    # Supprimer
    r = client.delete(f"/api/v1/me/recordings/{second['id']}", headers=auth(tok))
    assert r.status_code == 200 and r.json()["deleted"] is True
    assert client.get("/api/v1/me/recordings", headers=auth(tok)).json() == []
    assert client.get(f"/api/v1/recordings/{second['id']}/audio", headers=auth(tok)).status_code == 404
    assert client.get("/api/v1/me/rewards", headers=auth(tok)).json()["xp_pending"] == 0
    assert client.delete(f"/api/v1/me/recordings/{second['id']}", headers=auth(tok)).status_code == 404


def test_old_codes_are_renumbered_to_official_format(client):
    """Des sons et locuteurs créés avant le format officiel reçoivent E100041 / L1007, une seule fois."""
    from sqlalchemy import select

    from app.db import SessionLocal
    from app.models import Recording, Speaker
    from app.services import renumber_official_codes

    tok, consent = _contributor(client)
    rid = uuid.uuid4()
    assert _upload(client, tok, consent["id"], make_test_wav(3.0, freq=371), rec_id=rid).status_code == 201
    with SessionLocal() as db:
        rec = db.get(Recording, rid)
        rec.code, rec.speaker.code = "E" + rid.hex[:10].upper(), "LHCYADT"  # anciens formats
        db.commit()
        assert renumber_official_codes(db) == {"E": 1, "L": 1}
        rec = db.get(Recording, rid)
        assert re.fullmatch(r"E\d{6}", rec.code) and re.fullmatch(r"L\d{4}", rec.speaker.code)
        before = {r.code for r in db.scalars(select(Recording)).unique()}
        assert renumber_official_codes(db) == {"E": 0, "L": 0}  # idempotent : rien ne bouge
        assert {r.code for r in db.scalars(select(Recording)).unique()} == before
        assert len({s.code for s in db.scalars(select(Speaker))}) == db.query(Speaker).count()


def test_images_alternate_describe_and_name_object(client):
    """Chaque image : d'abord « décris », puis « comment dit-on <objet> » (traduction d'un mot français)."""
    ps = client.get("/api/v1/prompts?kind=image").json()
    assert len(ps) == 2 * len({p["image"]["id"] for p in ps})
    for describe, name in zip(ps[::2], ps[1::2]):
        assert describe["image"]["id"] == name["image"]["id"] and not describe["params"].get("objet_fr")
        assert name["params"]["objet_fr"] and name["params"]["objet_fr"] in name["text_ref"]
        assert name["domain"] == describe["domain"]


def test_public_licence_splits_and_near_duplicates(client):
    """CC BY 4.0 seulement sur accord explicite ; quasi-doublon écarté ; découpes et fiche de données dans le ZIP."""
    import array as _array

    admin = _staff(client, "admin", "admin-test-password")
    assert client.post("/api/v1/admin/staff", json={"username": "val_pub", "password": "motdepasse-solide",
                                                    "roles": ["validator"]}, headers=auth(admin)).status_code == 201
    val = _staff(client, "val_pub", "motdepasse-solide")
    base = make_test_wav(3.0, freq=503)
    pcm = _array.array("h", base[44:])
    pcm[8000] += 1  # un seul échantillon diffère : autre empreinte SHA-256, même enregistrement à l'oreille
    near = base[:44] + pcm.tobytes()
    codes = {}
    for name, uses, wav in (("public", ("research", "public_cc_by"), base),
                            ("prive", ("research",), make_test_wav(3.0, freq=611)),
                            ("copie", ("research", "public_cc_by"), near)):
        tok, consent = _contributor(client, uses=uses)
        rid = uuid.uuid4()
        up = _upload(client, tok, consent["id"], wav, rec_id=rid)
        assert up.status_code == 201, up.text
        codes[name] = up.json()["code"]
        client.post(f"/api/v1/recordings/{rid}/annotations", headers=auth(admin),
                    json={"transcription": f"phrase {name}", "translation_fr": f"Sens {name}"})
        assert client.post(f"/api/v1/recordings/{rid}/validations", json={"decision": "approve"},
                           headers=auth(val)).status_code == 200

    rep = client.post("/api/v1/admin/exports/check", json={"purpose": "public_cc_by"}, headers=auth(admin)).json()
    why = {e["id_son"]: " ".join(e["raisons"]) for e in rep["excluded_details"]}
    assert codes["public"] not in why
    assert "non autorisé" in why[codes["prive"]]  # accord de recherche seulement : jamais publié
    assert why[codes["copie"]] == f"quasi-doublon de {codes['public']}"

    exp = client.post("/api/v1/admin/exports", json={"purpose": "public_cc_by"}, headers=auth(admin)).json()
    zf = zipfile.ZipFile(io.BytesIO(client.get(f"/api/v1/admin/exports/{exp['id']}/download", headers=auth(admin)).content))
    meta = {m["id_son"]: m for m in csv.DictReader(io.StringIO(zf.read("metadonnees.csv").decode("utf-8-sig")))}
    assert set(meta) == {codes["public"]} and meta[codes["public"]]["licence"] == "CC BY 4.0"
    assert meta[codes["public"]]["decoupe"] == "train" and meta[codes["public"]]["type_texte"] == "mot"
    assert {"splits/train.csv", "splits/validation.csv", "splits/test.csv", "datasheet.md", "stats.json"} <= set(zf.namelist())
    assert codes["public"] in zf.read("splits/train.csv").decode("utf-8-sig")
    assert "CC BY 4.0" in zf.read("README.md").decode() and "CC BY 4.0" in zf.read("datasheet.md").decode()
    assert json.loads(zf.read("stats.json"))["prises"] == 1

    # Export de recherche : la même voix privée y figure, avec une licence restreinte
    rep = client.post("/api/v1/admin/exports/check", json={"purpose": "research"}, headers=auth(admin)).json()
    assert codes["prive"] not in {e["id_son"] for e in rep["excluded_details"]}


def test_speaker_splits_never_share_a_voice():
    from app.dataset_quality import assign_splits, text_type

    assert set(assign_splits(["L1001", "L1002"]).values()) == {"train"}
    five = assign_splits([f"L100{i}" for i in range(5)])
    assert sorted(five.values()) == ["test", "train", "train", "train", "validation"]
    many = assign_splits([f"L{1000 + i}" for i in range(200)])
    assert assign_splits([f"L{1000 + i}" for i in range(200)]) == many  # stable
    assert 0.65 < list(many.values()).count("train") / 200 < 0.95
    assert text_type("la marmite") == "mot" and text_type("Je veux du riz.") == "phrase"


def test_prompt_coverage_counts_distinct_voices(client):
    prompts = client.get("/api/v1/prompts?kind=sentence").json()
    pid = prompts[0]["id"]
    before = None
    for i, freq in enumerate((701, 733)):
        tok, consent = _contributor(client)
        if before is None:
            before = client.get("/api/v1/prompts/coverage?lang=fuf", headers=auth(tok)).json()["voices"].get(str(pid), 0)
        assert _upload(client, tok, consent["id"], make_test_wav(3.0, freq=freq), prompt_id=pid).status_code == 201
        cov = client.get("/api/v1/prompts/coverage?lang=fuf", headers=auth(tok)).json()
        assert cov["voices"][str(pid)] == before + i + 1 and pid in cov["mine"]
    assert client.get("/api/v1/prompts/coverage?lang=xx", headers=auth(tok)).status_code == 404


def test_lexicon_only_human_validated_pairs(client):
    """Le lexique ne montre que des paires validées par une autre personne, avec accord « éducation »."""
    admin = _staff(client, "admin", "admin-test-password")
    assert client.post("/api/v1/admin/staff", json={"username": "val_lex", "password": "motdepasse-solide",
                                                    "roles": ["validator"]}, headers=auth(admin)).status_code == 201
    val = _staff(client, "val_lex", "motdepasse-solide")
    made = {}
    for name, uses, freq, validate in (("ok", ("research", "education"), 811, True),
                                       ("pas_educ", ("research",), 823, True),
                                       ("pas_valide", ("research", "education"), 839, False)):
        tok, consent = _contributor(client, uses=uses)
        rid = uuid.uuid4()
        made[name] = _upload(client, tok, consent["id"], make_test_wav(3.0, freq=freq), rec_id=rid, lang="sus").json()["code"]
        client.post(f"/api/v1/recordings/{rid}/annotations", headers=auth(admin),
                    json={"transcription": f"Lex  {name}", "translation_fr": f"Mot {name}"})
        if validate:
            assert client.post(f"/api/v1/recordings/{rid}/validations", json={"decision": "approve"},
                               headers=auth(val)).status_code == 200
    lex = client.get("/api/v1/lexicon?lang=sus", headers=auth(tok)).json()["entries"]
    by_fr = {e["fr"]: e for e in lex}
    assert by_fr["Mot ok"]["local"] == "Lex ok" and by_fr["Mot ok"]["audio"] == [made["ok"]] and by_fr["Mot ok"]["voices"] == 1
    assert "Mot pas_educ" not in by_fr and "Mot pas_valide" not in by_fr


def test_offline_first_consent_and_prompt_by_text(client):
    """Premier lancement sans réseau : accord créé sur le téléphone, envoyé plus tard, sans doublon ;
    la phrase du catalogue embarqué est retrouvée par son texte."""
    tok = client.post("/api/v1/auth/device", json={}).json()["token"]
    assert client.put("/api/v1/me/speaker", json={"age_band": "18-29"}, headers=auth(tok)).status_code == 200
    cid = str(uuid.uuid4())
    body = {"id": cid, "document_version": "1.1", "uses": ["research", "public_cc_by"], "adult_confirmed": True,
            "withdrawal_code": "1234-5678-9012", "given_offline": True, "client_granted_at": "2026-12-17T09:00:00Z"}
    first = client.post("/api/v1/consents", json=body, headers=auth(tok))
    again = client.post("/api/v1/consents", json=body, headers=auth(tok))  # renvoi après coupure
    assert first.status_code == 201 and again.status_code == 200 and first.json()["id"] == again.json()["id"] == cid
    assert client.post("/api/v1/consents", json={**body, "withdrawal_code": "12-34"}, headers=auth(tok)).status_code == 422
    other = client.post("/api/v1/auth/device", json={}).json()["token"]
    client.put("/api/v1/me/speaker", json={}, headers=auth(other))
    assert client.post("/api/v1/consents", json=body, headers=auth(other)).status_code == 409  # pas l'accord d'un autre

    sentence = client.get("/api/v1/prompts?kind=sentence").json()[1]
    rid = uuid.uuid4()
    meta = {"id": str(rid), "language": "fuf", "consent_id": cid, "mode": "guided", "prompt_id": 999999,
            "prompt_text": sentence["text_ref"]}
    up = client.post("/api/v1/recordings", data={"metadata": json.dumps(meta)},
                     files={"audio": ("a.wav", make_test_wav(3.0, freq=877), "audio/wav")}, headers=auth(tok))
    assert up.status_code == 201, up.text
    assert up.json()["prompt_id"] == sentence["id"]  # retrouvée par son texte, pas par le numéro 999999
    # Le code de retrait choisi sur le téléphone fonctionne
    w = client.post(f"/api/v1/consents/{cid}/withdraw", json={"withdrawal_code": "1234-5678-9012"}, headers=auth(tok))
    assert w.status_code == 200, w.text
