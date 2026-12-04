def link_caregiver(client, patient, caregiver, perms):
    r = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    assert r.status_code == 201, r.text
    link_id = r.json()["link_id"]
    assert client.put(f"/links/{link_id}", json={"status": "Active"}, headers=caregiver["h"]).status_code == 200
    if perms:
        r = client.put(f"/links/{link_id}/permissions", json={"permissions": perms}, headers=patient["h"])
        assert r.status_code == 200, r.text
    return link_id


def setup(api):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    caregiver = api.signup("Caregiver", "Sara", "sara@example.com")
    caregiver["email"] = "sara@example.com"
    return patient, caregiver


def test_caregiver_has_no_access_before_permissions(client, api):
    patient, caregiver = setup(api)
    link_caregiver(client, patient, caregiver, perms=None)  # Active, but no permissions
    r = client.get(f"/patients/{patient['id']}/wallet/Allergies", headers=caregiver["h"])
    assert r.status_code == 403


def test_view_and_edit_are_separate_and_revoke_is_immediate(client, api):
    patient, caregiver = setup(api)
    link_id = link_caregiver(client, patient, caregiver,
                             [{"section": "Allergies", "can_view": True, "can_edit": False}])
    url = f"/patients/{patient['id']}/wallet/Allergies"
    assert client.get(url, headers=caregiver["h"]).status_code == 200
    assert client.put(url, json={"details": {"description": "Peanuts"}}, headers=caregiver["h"]).status_code == 403
    client.put(f"/links/{link_id}/permissions", headers=patient["h"],
               json={"permissions": [{"section": "Allergies", "can_view": True, "can_edit": True}]})
    assert client.put(url, json={"details": {"description": "Peanuts"}}, headers=caregiver["h"]).status_code == 200
    client.put(f"/links/{link_id}", json={"status": "Revoked"}, headers=patient["h"])
    assert client.get(url, headers=caregiver["h"]).status_code == 403  # takes effect at once


def test_other_patients_cannot_read_each_other(client, api):
    a = api.signup("Patient", "A", "a@example.com")
    b = api.signup("Patient", "B", "b@example.com")
    assert client.get(f"/patients/{a['id']}/wallet/Allergies", headers=b["h"]).status_code == 403


def test_allergies_can_be_added_but_not_updated(client, api):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    r = client.put("/wallet/Allergies", json={"details": {"description": "Dust"}}, headers=patient["h"])
    assert r.status_code == 200
    r = client.put("/wallet/Allergies", json={"record_id": r.json()["record_id"], "details": {"description": "x"}},
                   headers=patient["h"])
    assert r.status_code == 403  # the Design Document allows add and view only


def test_invitation_only_becomes_active_after_acceptance(client, api):
    patient, caregiver = setup(api)
    r = client.post("/links", json={"caregiver_email": "sara@example.com"}, headers=patient["h"])
    assert r.json()["status"] == "Pending"
    # the patient cannot accept on the caregiver's behalf
    link_id = r.json()["link_id"]
    assert client.put(f"/links/{link_id}", json={"status": "Active"}, headers=patient["h"]).status_code == 403
