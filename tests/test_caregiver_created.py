def make_profile(client, caregiver, features):
    r = client.post("/patient-profiles", json={"name": "Grandma", "features": features}, headers=caregiver["h"])
    assert r.status_code == 201, r.text
    return r.json()["patient"]["account_id"]


def test_creator_manages_profile_and_phone_pairs_once(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid = make_profile(client, sara, ["PersonalHealthWallet", "MedicineReminders"])
    # the creator can read and write the patient's wallet
    url = f"/patients/{pid}/wallet/Allergies"
    assert client.put(url, json={"details": {"description": "Dust"}}, headers=sara["h"]).status_code == 200
    # pairing code works once
    code = client.post("/pairing-codes", json={"patient_id": pid}, headers=sara["h"]).json()["code"]
    r = client.post("/pairings", json={"code": code})
    assert r.status_code == 200 and r.json()["features"]["FaceRecognition"] is False
    assert client.post("/pairings", json={"code": code}).status_code == 400
    # the patient's phone sees only the features the caregiver selected
    token = {"Authorization": f"Bearer {r.json()['access_token']}"}
    assert client.get("/wallet/Allergies", headers=token).status_code == 200


def test_wallet_feature_off_blocks_the_patient_phone(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid = make_profile(client, sara, ["MedicineReminders"])  # Wallet NOT selected
    code = client.post("/pairing-codes", json={"patient_id": pid}, headers=sara["h"]).json()["code"]
    token = {"Authorization": f"Bearer {client.post('/pairings', json={'code': code}).json()['access_token']}"}
    assert client.get("/wallet/Allergies", headers=token).status_code == 403


def test_another_caregiver_cannot_pair_or_read(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    omar = api.signup("Caregiver", "Omar", "omar@example.com")
    pid = make_profile(client, sara, ["PersonalHealthWallet"])
    assert client.post("/pairing-codes", json={"patient_id": pid}, headers=omar["h"]).status_code == 403
    assert client.get(f"/patients/{pid}/wallet/Allergies", headers=omar["h"]).status_code == 403
