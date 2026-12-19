"""Integration tests for PostgresCatalogRepository and FastAPI endpoints against pillsafe_dev."""

from __future__ import annotations

import os
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.core.postgres_catalog_repository import PostgresCatalogRepository
from app.main import create_app


def _get_database_url() -> str:
    env_url = os.environ.get("DATABASE_URL", "").strip()
    if env_url:
        return env_url
    env_file = Path(__file__).resolve().parents[1] / ".env"
    if env_file.exists():
        for line in env_file.read_text(encoding="utf-8").splitlines():
            if line.strip().startswith("DATABASE_URL="):
                return line.split("=", 1)[1].strip()
    return ""


DATABASE_URL = _get_database_url()
pytestmark = pytest.mark.skipif(not DATABASE_URL, reason="DATABASE_URL not configured")


def _mock_rxnorm_transport(rxnorm_calls: list[str]) -> httpx.MockTransport:
    def handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        rxnorm_calls.append(url)
        if url.endswith("/version.json"):
            return httpx.Response(200, json={"version": "2026-12-01"})
        if "/rxcui/900001/properties.json" in url:
            return httpx.Response(200, json={"properties": {"rxcui": "900001", "name": "TestRxNorm 500", "tty": "SCD"}})
        if "/rxcui/900001/related.json" in url:
            return httpx.Response(200, json={"relatedGroup": {"conceptGroup": [{"tty": "IN", "conceptProperties": [{"rxcui": "161", "name": "Acetaminophen"}]}]}})
        if "/rxcui/900001/allProperties.json" in url:
            return httpx.Response(200, json={"propConceptGroup": {"propConcept": []}})
        if "api.fda.gov" in url:
            return httpx.Response(404, json={"error": "not found"})
        return httpx.Response(404, json={"error": "not found"})

    return httpx.MockTransport(handler)


def test_postgres_catalog_repository_views_and_fail_closed_coverage() -> None:
    repo = PostgresCatalogRepository(DATABASE_URL, api_role="pillsafe_api_prod")

    versions = repo.list_dataset_versions()
    assert len(versions) >= 1
    assert all(v["dataset_id"].startswith(("CDCI:", "ONC_HP_DDI:")) for v in versions)

    results = repo.search_medicines_by_name("a", limit=5)
    assert len(results) >= 1
    med, score = results[0]
    assert isinstance(med["medicine_id"], int)
    assert len(med["salts"]) >= 1
    assert isinstance(med["salts"][0]["salt_id"], int)
    assert 0.0 <= score <= 100.0

    # No production DDI coverage baseline -> empty covered set -> fail-closed
    assert repo.get_ddi_covered_salt_ids() == set()


def test_fastapi_search_confirm_detail_and_check_against_postgres(tmp_path: Path) -> None:
    rxnorm_calls: list[str] = []
    settings = Settings(
        cache_db_path=str(tmp_path / "test_cache.db"),
        database_url=DATABASE_URL,
        postgres_api_role="pillsafe_api_prod",
    )
    app = create_app(settings=settings, transport=_mock_rxnorm_transport(rxnorm_calls))
    with TestClient(app) as client:
        # 1. Search verified medicines (including >50-match brands like Dolo, Crocin, Calpol)
        search_resp = client.get("/api/v1/medicines/search", params={"q": "dolo 650", "limit": 5})
        assert search_resp.status_code == 200
        search_data = search_resp.json()
        assert len(search_data["results"]) >= 1
        assert any("dolo 650" in r["brand_name"].lower() for r in search_data["results"])
        med = search_data["results"][0]
        med_id = med["medicine_id"]
        assert isinstance(med_id, int)

        # 2. Valid PostgreSQL medicine detail retrieval (must NOT call RxNorm)
        rxnorm_calls.clear()
        detail_resp = client.get(f"/api/v1/medicines/{med_id}")
        assert detail_resp.status_code == 200
        detail_data = detail_resp.json()
        assert detail_data["id"] == str(med_id)
        assert detail_data["brand_name"] == med["brand_name"]
        assert len(detail_data["active_ingredients"]) >= 1
        assert rxnorm_calls == []

        # 3. Unknown PostgreSQL medicine detail retrieval -> 404 without calling RxNorm
        rxnorm_calls.clear()
        unknown_detail = client.get("/api/v1/medicines/999999999")
        assert unknown_detail.status_code == 404
        assert rxnorm_calls == []

        # 4. Confirmation safeguard (confirmed=false -> 400)
        reject_resp = client.post(
            "/api/v1/medicines/confirm",
            json={"medicine_id": str(med_id), "confirmed": False},
        )
        assert reject_resp.status_code == 400

        # 5. Valid PostgreSQL medicine confirmation -> 201 + appears in /medicine-list
        rxnorm_calls.clear()
        confirm_resp = client.post(
            "/api/v1/medicines/confirm",
            json={"medicine_id": str(med_id), "confirmed": True, "user_dosage_note": "After meal"},
        )
        assert confirm_resp.status_code == 201
        confirm_data = confirm_resp.json()
        assert confirm_data["id"] == str(med_id)
        assert confirm_data["user_dosage_note"] == "After meal"
        assert rxnorm_calls == []

        list_resp = client.get("/api/v1/medicine-list")
        assert list_resp.status_code == 200
        assert list_resp.json()["total"] == 1

        # 6. Unknown PostgreSQL medicine confirmation -> 404 without calling RxNorm
        rxnorm_calls.clear()
        unknown_confirm = client.post(
            "/api/v1/medicines/confirm",
            json={"medicine_id": "999999999", "confirmed": True},
        )
        assert unknown_confirm.status_code == 404
        assert rxnorm_calls == []

        # 7. Explicitly namespaced RxNorm detail & confirm still work
        rx_detail = client.get("/api/v1/medicines/rxcui:900001")
        assert rx_detail.status_code == 200
        assert rx_detail.json()["id"] == "rxcui:900001"

        rx_confirm = client.post(
            "/api/v1/medicines/confirm",
            json={"medicine_id": "rxcui:900001", "confirmed": True},
        )
        assert rx_confirm.status_code == 201
        assert rx_confirm.json()["id"] == "rxcui:900001"

        # 8. Check safety -> out-of-scope pair must return grey ("Could not check")
        check_resp = client.post("/api/v1/check", json={"medicine_ids": [med_id]})
        assert check_resp.status_code == 200
        assert check_resp.json()["overall"] == "grey"

        # 9. Known ONC High-Priority Major pair (nitroglycerin + sildenafil) -> red
        nitro_res = client.get("/api/v1/medicines/search", params={"q": "nitroglycerin", "limit": 1}).json()["results"]
        sild_res = client.get("/api/v1/medicines/search", params={"q": "sildenafil", "limit": 1}).json()["results"]
        if nitro_res and sild_res:
            red_resp = client.post(
                "/api/v1/check",
                json={"medicine_ids": [nitro_res[0]["medicine_id"], sild_res[0]["medicine_id"]]},
            )
            assert red_resp.status_code == 200
            red_data = red_resp.json()
            assert red_data["overall"] == "red"
            assert any(i["severity"] == "major" for i in red_data["interactions"])

        # 10. Health endpoint reports PostgreSQL status without leaking credentials
        health_resp = client.get("/health")
        assert health_resp.status_code == 200
        hdata = health_resp.json()
        assert hdata["status"] == "ok"
        assert hdata["repository_backend"] == "postgresql"
        assert hdata["database_available"] is True
        assert hdata["database"]["backend"] == "postgresql"
        assert hdata["database"]["available"] is True
        assert "cache" in hdata
        assert "postgresql://" not in health_resp.text


def test_postgres_unavailable_returns_503(tmp_path: Path) -> None:
    rxnorm_calls: list[str] = []
    settings = Settings(
        cache_db_path=str(tmp_path / "test_cache.db"),
        database_url="postgresql://postgres:secret_pw_123@127.0.0.1:59999/unavailable",
        postgres_api_role="pillsafe_api_prod",
    )
    app = create_app(settings=settings, transport=_mock_rxnorm_transport(rxnorm_calls))
    with TestClient(app) as client:
        search_resp = client.get("/api/v1/medicines/search", params={"q": "dolo"})
        assert search_resp.status_code == 503

        det_resp = client.get("/api/v1/medicines/1")
        assert det_resp.status_code == 503

        conf_resp = client.post(
            "/api/v1/medicines/confirm",
            json={"medicine_id": "1", "confirmed": True},
        )
        assert conf_resp.status_code == 503

        check_resp = client.post("/api/v1/check", json={"medicine_ids": [1]})
        assert check_resp.status_code == 503

        health_resp = client.get("/health")
        assert health_resp.status_code == 200
        hdata = health_resp.json()
        assert hdata["status"] == "degraded"
        assert hdata["repository_backend"] == "postgresql"
        assert hdata["database_available"] is False
        assert "secret_pw_123" not in health_resp.text
        assert "postgresql://" not in health_resp.text
