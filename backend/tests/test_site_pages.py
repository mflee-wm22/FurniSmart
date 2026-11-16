"""Public home page and privacy policy (linked from the Google sign-in consent screen)."""

from fastapi.testclient import TestClient

from app.main import app

# Without "with", TestClient does not run the lifespan, so no model is loaded.
client = TestClient(app)


def test_home_page_links_to_privacy_policy():
    r = client.get("/")
    assert r.status_code == 200
    assert r.headers["content-type"].startswith("text/html")
    assert 'href="/privacy"' in r.text


def test_privacy_policy_mentions_google_data_and_deletion():
    r = client.get("/privacy")
    assert r.status_code == 200
    assert "Privacy Policy" in r.text
    assert "Google API Services User Data Policy" in r.text
    assert "Delete account" in r.text


def test_stylesheet():
    r = client.get("/style.css")
    assert r.status_code == 200
    assert r.headers["content-type"].startswith("text/css")
