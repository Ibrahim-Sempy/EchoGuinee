"""Fonctions enrichies : administration du référentiel, relecture des textes, quiz, défis, badges."""
import json
import uuid

from app.audio import make_test_wav

from .conftest import auth


def _admin(client):
    return auth(client.post("/api/v1/auth/login", json={"username": "admin", "password": "admin-test-password"}).json()["token"])


def _staff(client, admin, name, roles):
    client.post("/api/v1/admin/staff", json={"username": name, "password": "motdepasse-solide", "roles": roles}, headers=admin)
    r = client.post("/api/v1/auth/login", json={"username": name, "password": "motdepasse-solide"})
    assert r.status_code == 200, r.text
    return auth(r.json()["token"])


def _contributor(client, uses):
    h = auth(client.post("/api/v1/auth/device", json={}).json()["token"])
    client.put("/api/v1/me/speaker", json={"region": "Kankan", "mother_language": "emk"}, headers=h)
    c = client.post("/api/v1/consents", json={"document_version": "1.1", "uses": uses, "adult_confirmed": True}, headers=h).json()
    return h, c


def test_language_management_and_instruction_audio(client):
    admin = _admin(client)
    r = client.post("/api/v1/admin/languages", json={"iso_code": "bsp", "name_fr": "Baga", "native_name": "Baga"}, headers=admin)
    assert r.status_code == 201
    lid = r.json()["id"]
    assert client.post("/api/v1/admin/languages", json={"iso_code": "bsp", "name_fr": "Doublon", "native_name": "Doublon"}, headers=admin).status_code == 409
    # Ajoutée mais collecte fermée par défaut
    assert next(l for l in client.get("/api/v1/languages").json() if l["iso_code"] == "bsp")["collection_enabled"] is False
    r = client.patch(f"/api/v1/admin/languages/{lid}", json={"collection_enabled": True, "target_recordings": 50}, headers=admin)
    assert r.json()["collection_enabled"] and r.json()["target_recordings"] == 50

    wav = make_test_wav(1.5)
    r = client.post("/api/v1/admin/instructions", data={"key": "welcome", "language": "bsp"},
                    files={"audio": ("w.wav", wav, "audio/wav")}, headers=admin)
    assert r.status_code == 201, r.text
    assert client.get("/api/v1/instructions/welcome?lang=bsp").content == wav
    assert "welcome" in next(l for l in client.get("/api/v1/admin/languages", headers=admin).json() if l["iso_code"] == "bsp")["instruction_keys"]
    assert client.delete("/api/v1/admin/instructions/bsp/welcome", headers=admin).status_code == 200
    assert client.get("/api/v1/instructions/welcome?lang=bsp").status_code == 404
    # Non-admin refusé
    tok = auth(client.post("/api/v1/auth/device", json={}).json()["token"])
    assert client.post("/api/v1/admin/languages", json={"iso_code": "xyz", "name_fr": "Essai", "native_name": "Essai"}, headers=tok).status_code == 403


def test_prompt_management(client):
    admin = _admin(client)
    r = client.post("/api/v1/admin/prompts", json={"kind": "sentence", "domain": "telecom", "text_ref": "Je veux un pass de 1 Go.",
                                                   "intent": "ACHAT_PASS_INTERNET", "params": {"volume": "1Go"}}, headers=admin)
    assert r.status_code == 201, r.text
    pid = r.json()["id"]
    assert client.post("/api/v1/admin/prompts", json={"kind": "sentence", "domain": "telecom", "text_ref": "x x",
                                                      "intent": "ACHAT_PASS_INTERNET", "params": {"couleur": "rouge"}}, headers=admin).status_code == 422
    assert any(p["id"] == pid for p in client.get("/api/v1/prompts?kind=sentence").json())
    client.patch(f"/api/v1/admin/prompts/{pid}", json={"is_active": False}, headers=admin)
    assert not any(p["id"] == pid for p in client.get("/api/v1/prompts?kind=sentence").json())


def test_staff_management_and_partner_key_revocation(client):
    admin = _admin(client)
    _staff(client, admin, "ann_m", ["annotator"])
    sid = next(s["id"] for s in client.get("/api/v1/admin/staff", headers=admin).json() if s["username"] == "ann_m")
    token = client.post("/api/v1/auth/login", json={"username": "ann_m", "password": "motdepasse-solide"}).json()["token"]
    r = client.patch(f"/api/v1/admin/staff/{sid}", json={"is_active": False}, headers=admin)
    assert r.json()["is_active"] is False
    assert client.get("/api/v1/auth/me", headers=auth(token)).status_code == 401  # sessions coupées
    me = client.get("/api/v1/auth/me", headers=admin).json()["id"]
    assert client.patch(f"/api/v1/admin/staff/{me}", json={"roles": ["annotator"]}, headers=admin).status_code == 409

    key = client.post("/api/v1/admin/partner-keys", json={"label": "Test"}, headers=admin).json()["api_key"]
    assert client.get("/api/v1/partner/v1/intents", headers={"X-API-Key": key}).status_code == 200
    kid = client.get("/api/v1/admin/partner-keys", headers=admin).json()[0]["id"]
    client.delete(f"/api/v1/admin/partner-keys/{kid}", headers=admin)
    assert client.get("/api/v1/partner/v1/intents", headers={"X-API-Key": key}).status_code == 401
    assert "api_key" not in json.dumps(client.get("/api/v1/admin/partner-keys", headers=admin).json())


def test_text_review_rewards_and_badge(client):
    admin = _admin(client)
    val = _staff(client, admin, "val_t", ["validator"])
    h, _ = _contributor(client, ["research"])
    tid = str(uuid.uuid4())
    assert client.post("/api/v1/texts", json={"id": tid, "language": "emk", "kind": "proverb", "text": "Kuma kɔrɔ"}, headers=h).status_code == 201
    assert any(t["id"] == tid for t in client.get("/api/v1/review/texts", headers=val).json())
    assert client.get("/api/v1/review/texts", headers=h).status_code == 403
    assert client.post(f"/api/v1/texts/{tid}/review", json={"decision": "validated"}, headers=val).json()["status"] == "validated"
    assert client.post(f"/api/v1/texts/{tid}/review", json={"decision": "rejected"}, headers=val).status_code == 409
    p = client.get("/api/v1/me/progress", headers=h).json()
    assert p["xp"] == 5 and p["validated_texts"] == 1
    assert next(b for b in p["badges"] if b["code"] == "plume")["earned"]


def test_quiz_uses_only_education_consent(client):
    admin = _admin(client)
    val = _staff(client, admin, "val_q", ["validator"])
    # Voix A : usage éducation autorisé ; voix B : recherche seulement
    ids, codes = {}, {}
    for name, uses, freq in (("edu", ["education"], 410), ("res", ["research"], 420)):
        h, c = _contributor(client, uses)
        rid = str(uuid.uuid4())
        meta = {"id": rid, "language": "emk", "consent_id": c["id"], "transcription": f"phrase {name}"}
        up = client.post("/api/v1/recordings", data={"metadata": json.dumps(meta)},
                         files={"audio": ("a.wav", make_test_wav(3.0, freq=freq), "audio/wav")}, headers=h)
        assert up.status_code == 201
        codes[name] = up.json()["code"]
        # Le sens en français est ajouté par un annotateur
        client.post(f"/api/v1/recordings/{rid}/annotations", headers=admin,
                    json={"transcription": f"phrase {name}", "translation_fr": f"Sens {name}"})
        assert client.post(f"/api/v1/recordings/{rid}/validations", json={"decision": "approve"}, headers=val).status_code == 200
        ids[name] = rid
    player = auth(client.post("/api/v1/auth/device", json={}).json()["token"])
    seen = set()
    for _ in range(15):
        q = client.get("/api/v1/quiz/next?lang=emk&kind=voice", headers=player).json()
        assert q["available"] and q["pool_size"] == 1
        seen.add(q["question_id"])
        assert "Sens edu" in q["options"]
    assert seen == {codes["edu"]}
    code = seen.pop()
    assert client.get(f"/api/v1/quiz/audio/{code}", headers=player).status_code == 200
    assert client.get(f"/api/v1/quiz/audio/{codes['res']}", headers=player).status_code == 404
    assert client.post("/api/v1/quiz/answer", json={"question_id": code, "choice": "Sens edu"}, headers=player).json()["correct"]


def test_community_stats_hide_small_regions(client):
    s = client.get("/api/v1/community/stats").json()
    assert s["total_validated"] >= 1
    # Aucune région avec moins de K locuteurs n'apparaît
    assert all(r["region"] for r in s["regions"])
    assert s["k_anonymity"] == 3


def test_quiz_culture_always_available(client):
    player = auth(client.post("/api/v1/auth/device", json={}).json()["token"])
    # Aucune voix validée : « voice » le dit, « auto » propose « Nos langues ».
    assert client.get("/api/v1/quiz/next?lang=fuf&kind=voice", headers=player).json()["available"] is False
    seen = []
    for _ in range(16):
        q = client.get("/api/v1/quiz/next?lang=fuf&seen=" + ",".join(seen), headers=player).json()
        assert q["available"] and q["type"] == "culture" and q["audio_url"] is None
        assert len(q["options"]) == 4 and len(set(q["options"])) == 4
        assert q["question_id"] not in seen  # pas de répétition avant d'avoir tout vu
        seen.append(q["question_id"])
    from app.quiz_culture import QUESTIONS, by_id
    assert len(seen) == len(QUESTIONS)
    good = by_id(seen[0])["a"]
    r = client.post("/api/v1/quiz/answer", json={"question_id": seen[0], "choice": good}, headers=player).json()
    assert r["correct"] and r["explanation"]
    r = client.post("/api/v1/quiz/answer", json={"question_id": seen[0], "choice": "faux"}, headers=player).json()
    assert not r["correct"] and r["answer"] == good
    assert client.post("/api/v1/quiz/answer", json={"question_id": "culture-999", "choice": "x"}, headers=player).status_code == 404


def test_referral_rewarded_on_first_validation_and_leaderboard(client):
    admin = _admin(client)
    val = _staff(client, admin, "val_ref", ["validator"])
    sponsor, _ = _contributor(client, ["research"])
    code = client.get("/api/v1/me/referral", headers=sponsor).json()["code"]
    filleul, c = _contributor(client, ["research"])
    # Règles : code inconnu, soi-même, une seule fois, pas de parrainage croisé
    assert client.post("/api/v1/me/referral", json={"code": "UXXXXXX"}, headers=filleul).status_code == 404
    assert client.post("/api/v1/me/referral", json={"code": code}, headers=sponsor).status_code == 422
    r = client.post("/api/v1/me/referral", json={"code": code.lower()}, headers=filleul)
    assert r.status_code == 200 and r.json()["sponsor"] == code
    assert client.post("/api/v1/me/referral", json={"code": code}, headers=filleul).status_code == 409
    mine = client.get("/api/v1/me/referral", headers=filleul).json()["code"]
    assert client.post("/api/v1/me/referral", json={"code": mine}, headers=sponsor).status_code == 422
    assert client.get("/api/v1/me/referral", headers=sponsor).json()["confirmed"] == 0
    # Récompense seulement quand la 1re voix du filleul est validée, et une seule fois
    for k in range(2):
        rid = str(uuid.uuid4())
        meta = {"id": rid, "language": "emk", "consent_id": c["id"], "transcription": f"ref {k}"}
        client.post("/api/v1/recordings", data={"metadata": json.dumps(meta)},
                    files={"audio": ("a.wav", make_test_wav(3.0, freq=300 + 40 * k), "audio/wav")}, headers=filleul)
        client.post(f"/api/v1/recordings/{rid}/annotations", headers=admin, json={"transcription": f"ref {k}"})
        assert client.post(f"/api/v1/recordings/{rid}/validations", json={"decision": "approve"}, headers=val).status_code == 200
    st = client.get("/api/v1/me/referral", headers=sponsor).json()
    assert (st["invited"], st["confirmed"], st["xp_earned"]) == (1, 1, 50)
    assert client.get("/api/v1/me/progress", headers=sponsor).json()["xp"] == 50
    # Classement : pseudonymes seulement, équipe exclue, mon rang renvoyé
    lb = client.get("/api/v1/leaderboard", headers=sponsor).json()
    assert lb["me"]["pseudonym"] == code and lb["me"]["xp"] == 50
    assert all(set(row) == {"rank", "pseudonym", "xp", "level", "me"} for row in lb["top"])
    assert not any(row["pseudonym"].startswith("S") for row in lb["top"])
    assert client.get("/api/v1/leaderboard", headers=val).json()["note"]
    com = client.get("/api/v1/admin/community", headers=admin).json()
    assert com["referrals"] >= 1 and com["referrals_confirmed"] >= 1 and com["top"]
    assert client.get("/api/v1/admin/community", headers=val).status_code == 403


def test_review_summary_explains_empty_queue(client):
    admin = _admin(client)
    h, c = _contributor(client, ["research"])
    rid = str(uuid.uuid4())
    meta = {"id": rid, "language": "emk", "consent_id": c["id"]}
    client.post("/api/v1/recordings", data={"metadata": json.dumps(meta)},
                files={"audio": ("a.wav", make_test_wav(3.0, freq=520), "audio/wav")}, headers=h)
    before = client.get("/api/v1/review/summary", headers=admin).json()
    client.post(f"/api/v1/recordings/{rid}/annotations", headers=admin, json={"transcription": "x"})
    after = client.get("/api/v1/review/summary", headers=admin).json()
    assert after["to_annotate"] == before["to_annotate"] - 1
    assert after["blocked_own_work"] == before["blocked_own_work"] + 1  # l'admin ne valide pas sa propre annotation


def test_leaderboard_excludes_minors(client):
    from app.db import SessionLocal
    from app.models import RewardEvent, User

    h, _ = _contributor(client, ["research"])
    code = client.get("/api/v1/me/referral", headers=h).json()["code"]
    with SessionLocal() as db:
        u = db.query(User).filter_by(pseudonym=code).one()
        u.is_minor = True
        db.add(RewardEvent(user_id=u.id, reason="text_validated", status="confirmed", xp=999, coins=0))
        db.commit()
    lb = client.get("/api/v1/leaderboard", headers=h).json()
    assert lb["me"] is None and code not in [r["pseudonym"] for r in lb["top"]] and lb["note"]


def test_quiz_coins_streak_cap_and_offline(client):
    from app.quiz_culture import QUESTIONS
    from app.routers.community import QUIZ_DAILY_CAP

    p = auth(client.post("/api/v1/auth/device", json={}).json()["token"])
    pack = client.get("/api/v1/quiz/pack", headers=p).json()
    assert len(pack["questions"]) == len(QUESTIONS) and pack["questions"][0]["answer"]
    ans = lambda i, ok=True, off=False: client.post("/api/v1/quiz/answer", headers=p, json={
        "question_id": f"culture-{i}", "choice": QUESTIONS[i]["a"] if ok else "faux", "offline": off}).json()
    r1 = ans(0)
    assert r1["correct"] and r1["coins"] == 2 and r1["streak"] == 1 and r1["wallet"] == 2
    assert ans(0)["coins"] == 0  # même question : une seule récompense par jour
    r3 = ans(1, off=True)
    assert r3["streak"] == 3 and r3["bonus"] == 3 and r3["coins"] == 5  # 3 bonnes d'affilée : bonus
    miss = ans(2, ok=False)
    assert not miss["correct"] and miss["coins"] == 0 and miss["streak"] == 0
    for i in range(3, len(QUESTIONS)):
        ans(i)
    me = client.get("/api/v1/quiz/me", headers=p).json()
    assert me["earned_today"] <= QUIZ_DAILY_CAP and me["daily_left"] == QUIZ_DAILY_CAP - me["earned_today"]
    assert me["earned_today"] == QUIZ_DAILY_CAP  # 16 questions dépassent le plafond
    # Les pièces de quiz ne donnent aucun XP : pas d'effet sur le classement
    assert client.get("/api/v1/me/progress", headers=p).json()["xp"] == 0
    admin = _admin(client)
    st = client.get("/api/v1/admin/quiz-stats", headers=admin).json()
    assert st["answers"] >= 17 and st["offline_answers"] >= 1 and st["hardest"]


def test_pseudonym_change_rules_and_admin_reset(client):
    a = auth(client.post("/api/v1/auth/device", json={}).json()["token"])
    b = auth(client.post("/api/v1/auth/device", json={}).json()["token"])
    put = lambda h, v: client.put("/api/v1/auth/me/pseudonym", headers=h, json={"pseudonym": v})
    r = put(a, "Fanta Kéïta")
    assert r.status_code == 200 and r.json()["pseudonym"] == "Fanta_Keita"
    assert put(b, "fanta_keita").status_code == 409  # unique, sans tenir compte de la casse
    assert put(b, "ab").status_code == 422
    assert put(b, "SuperAdmin").status_code == 422
    assert put(b, "a<script>").status_code == 422
    # Le code de parrainage suit le pseudonyme, quelle que soit la casse saisie
    assert client.post("/api/v1/me/referral", headers=b, json={"code": "FANTA_KEITA"}).status_code == 200
    put(a, "Fanta2"), put(a, "Fanta3")
    assert put(a, "Fanta4").status_code == 429  # 3 changements par jour
    admin = _admin(client)
    assert put(admin, "Chef").status_code == 403
    rows = client.get("/api/v1/admin/contributors?q=fanta3", headers=admin).json()
    assert len(rows) == 1 and rows[0]["pseudonym_changes"] == 3
    new = client.post(f"/api/v1/admin/users/{rows[0]['id']}/reset-pseudonym", headers=admin).json()["pseudonym"]
    assert new.startswith("U") and client.get("/api/v1/auth/me", headers=a).json()["pseudonym"] == new


def test_export_include_review_marks_a_revoir(client):
    import csv
    import io
    import zipfile

    admin = _admin(client)
    h, c = _contributor(client, ["research"])
    rid = str(uuid.uuid4())
    client.post("/api/v1/recordings", data={"metadata": json.dumps({"id": rid, "language": "emk", "consent_id": c["id"]})},
                files={"audio": ("a.wav", make_test_wav(3.0, freq=480), "audio/wav")}, headers=h)
    client.post(f"/api/v1/recordings/{rid}/annotations", headers=admin, json={"transcription": "x", "translation_fr": "Il pleut."})
    def statuts(include):
        e = client.post("/api/v1/admin/exports", json={"purpose": "research", "include_review": include}, headers=admin).json()
        z = zipfile.ZipFile(io.BytesIO(client.get(f"/api/v1/admin/exports/{e['id']}/download", headers=admin).content))
        return {r["phrase_fr"]: r["statut"] for r in csv.DictReader(io.StringIO(z.read("donnees.csv").decode("utf-8-sig")))}
    assert "Il pleut." not in statuts(False)
    assert statuts(True)["Il pleut."] == "à revoir"


def test_staff_password_change_closes_other_sessions(client):
    admin = _admin(client)
    _staff(client, admin, "motdepasse1", ["validator"])
    old = client.post("/api/v1/auth/login", json={"username": "motdepasse1", "password": "motdepasse-solide"}).json()["token"]
    other = client.post("/api/v1/auth/login", json={"username": "motdepasse1", "password": "motdepasse-solide"}).json()["token"]
    url = "/api/v1/auth/me/password"
    assert client.put(url, json={"current_password": "faux-mot-de-passe", "new_password": "nouveau-solide-1"}, headers=auth(old)).status_code == 400
    assert client.put(url, json={"current_password": "motdepasse-solide", "new_password": "court"}, headers=auth(old)).status_code == 422
    r = client.put(url, json={"current_password": "motdepasse-solide", "new_password": "nouveau-solide-1"}, headers=auth(old))
    assert r.status_code == 200, r.text
    new = r.json()["token"]
    assert client.get("/api/v1/auth/me", headers=auth(new)).status_code == 200
    assert client.get("/api/v1/auth/me", headers=auth(other)).status_code == 401  # autres sessions fermées
    assert client.post("/api/v1/auth/login", json={"username": "motdepasse1", "password": "motdepasse-solide"}).status_code == 401
    assert client.post("/api/v1/auth/login", json={"username": "motdepasse1", "password": "nouveau-solide-1"}).status_code == 200
    # Un contributeur n'a pas de mot de passe (pas de compte) : refusé.
    dev = client.post("/api/v1/auth/device", json={}).json()["token"]
    assert client.put(url, json={"current_password": "x", "new_password": "nouveau-solide-1"}, headers=auth(dev)).status_code == 403
