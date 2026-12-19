"""Unit and integration tests for PillSafe API endpoints, caching, OCR, and safety rules."""

from __future__ import annotations

import json
from pathlib import Path
import sqlite3

import httpx
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.services.ocr_normalizer import normalize_ocr_text


def _make_settings(tmp_path: Path, **overrides: object) -> Settings:
    cdci_dir = tmp_path / "cdci"
    cdci_dir.mkdir(parents=True, exist_ok=True)
    defaults: dict[str, object] = {
        "cache_db_path": str(tmp_path / "cache.db"),
        "database_url": "",
        "cdci_data_dir": str(cdci_dir),
        "abdm_client_id": "",
        "abdm_client_secret": "",
        "drugbank_api_key": "",
        "openfda_api_key": "",
    }
    defaults.update(overrides)
    return Settings(**defaults)


def _mock_transport(call_counts: dict[str, int] | None = None, *, rxnorm_429: bool = False) -> httpx.MockTransport:
    counts = call_counts if call_counts is not None else {}

    def handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        counts[url] = counts.get(url, 0) + 1

        if "rxnav.nlm.nih.gov" in url:
            if rxnorm_429 and "/version.json" not in url:
                return httpx.Response(429, json={"error": "rate limit"})
            if url.endswith("/version.json"):
                return httpx.Response(200, json={"version": "2026-11-01", "apiVersion": "3.1"})
            if "/drugs.json" in url:
                return httpx.Response(
                    200,
                    json={
                        "drugGroup": {
                            "conceptGroup": [
                                {
                                    "tty": "SCD",
                                    "conceptProperties": [
                                        {"rxcui": "900001", "name": "TestSubstanceA 500 MG Oral Tablet"}
                                    ],
                                }
                            ]
                        }
                    },
                )
            if "/approximateTerm.json" in url:
                return httpx.Response(
                    200,
                    json={
                        "approximateGroup": {
                            "candidate": [
                                {"rxcui": "900001", "score": "92"},
                            ]
                        }
                    },
                )
            if "/rxcui/900001/properties.json" in url:
                return httpx.Response(
                    200,
                    json={
                        "properties": {
                            "rxcui": "900001",
                            "name": "TestSubstanceA 500 MG Oral Tablet",
                            "tty": "SCD",
                        }
                    },
                )
            if "/rxcui/900002/properties.json" in url:
                return httpx.Response(
                    200,
                    json={
                        "properties": {
                            "rxcui": "900002",
                            "name": "TestSubstanceA 650 MG Oral Tablet",
                            "tty": "SCD",
                        }
                    },
                )
            if "/rxcui/900003/properties.json" in url:
                return httpx.Response(
                    200,
                    json={
                        "properties": {
                            "rxcui": "900003",
                            "name": "TestSubstanceB 10 MG Oral Tablet",
                            "tty": "SCD",
                        }
                    },
                )
            if "/rxcui/900001/related.json" in url or "/rxcui/900002/related.json" in url:
                return httpx.Response(
                    200,
                    json={
                        "relatedGroup": {
                            "conceptGroup": [
                                {
                                    "tty": "IN",
                                    "conceptProperties": [
                                        {"rxcui": "1001", "name": "TestSubstanceA"}
                                    ],
                                }
                            ]
                        }
                    },
                )
            if "/rxcui/900003/related.json" in url:
                return httpx.Response(
                    200,
                    json={
                        "relatedGroup": {
                            "conceptGroup": [
                                {
                                    "tty": "IN",
                                    "conceptProperties": [
                                        {"rxcui": "1002", "name": "TestSubstanceB"}
                                    ],
                                }
                            ]
                        }
                    },
                )
            if "/allProperties.json" in url:
                return httpx.Response(
                    200,
                    json={"propConceptGroup": {"propConcept": [{"propName": "RxNorm Name", "propValue": "TestSubstanceA"}]}},
                )
            if "/properties.json" in url:
                return httpx.Response(200, json={})

        if "api.fda.gov" in url:
            if "900001" in url or "TestSubstanceA" in url:
                return httpx.Response(
                    200,
                    json={
                        "meta": {"last_updated": "2026-10-15"},
                        "results": [
                            {
                                "openfda": {"rxcui": ["900001"], "substance_name": ["TESTSUBSTANCEA"]},
                                "warnings": ["Sample FDA label warning text."],
                                "boxed_warning": [],
                                "contraindications": ["Sample contraindication text."],
                                "dosage_and_administration": ["Sample label dosage text."],
                                "drug_interactions": ["Sample FDA label interaction reference text."],
                            }
                        ],
                    },
                )
            return httpx.Response(404, json={"error": {"code": "NOT_FOUND", "message": "No matches found!"}})

        return httpx.Response(404, json={"error": "unmocked url"})

    return httpx.MockTransport(handler)


def test_ocr_normalizer_strips_packaging_noise() -> None:
    raw = """
    B.No. AB1234 Mfg Date: 01/2026 Exp Date: 12/2028
    MRP Rs. 45.00 Incl. of all taxes
    TestBrand 500mg + TestCoAgent 650mg Tablets IP
    Keep out of reach of children
    """
    result = normalize_ocr_text(raw, is_ocr=True)
    normalized = str(result["normalized_query"])
    assert "AB1234" not in normalized
    assert "45.00" not in normalized
    assert "500 mg" in normalized
    assert "650 mg" in normalized
    assert any("TestBrand" in token for token in result["search_terms"])  # type: ignore[operator]


def test_health_reports_sources_and_cache(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    client = TestClient(app)

    resp = client.get("/health")
    assert resp.status_code == 200
    data = resp.json()
    assert data["status"] == "ok"
    assert "disclaimer" in data
    source_names = {src["source_name"]: src for src in data["sources"]}
    assert source_names["NLM RxNorm (RxNav REST API)"]["available"] is True
    assert source_names["NLM RxNorm (RxNav REST API)"]["dataset_version"] == "2026-11-01"
    assert source_names["DrugBank Drug-Drug Interaction API"]["available"] is False
    assert source_names["NRCeS Common Drug Codes for India (CDCI)"]["available"] is False
    assert source_names["ABDM Drug Registry"]["available"] is False


def test_search_returns_flutter_contract_and_caches_results(tmp_path: Path) -> None:
    counts: dict[str, int] = {}
    app = create_app(_make_settings(tmp_path), transport=_mock_transport(counts))
    client = TestClient(app)

    resp1 = client.get("/api/v1/medicines/search", params={"q": "TestSubstanceA 500mg Tablets IP", "is_ocr": True})
    assert resp1.status_code == 200
    body = resp1.json()
    assert body["query"] == "TestSubstanceA 500mg Tablets IP"
    assert len(body["results"]) >= 1
    first = body["results"][0]
    assert isinstance(first["medicine_id"], int)
    assert first["brand_name"]
    assert 0.0 <= first["match_score"] <= 1.0
    assert isinstance(first["salts"][0]["id"], int)
    assert first["salts"][0]["name"] == "testsubstancea"

    calls_after_first = sum(counts.values())
    resp2 = client.get("/api/v1/medicines/search", params={"q": "TestSubstanceA 500mg Tablets IP", "is_ocr": True})
    assert resp2.status_code == 200
    assert resp2.json()["results"][0]["medicine_id"] == first["medicine_id"]
    assert sum(counts.values()) == calls_after_first


def test_search_returns_503_when_all_sources_fail(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport(rxnorm_429=True))
    client = TestClient(app)

    resp = client.get("/api/v1/medicines/search", params={"q": "TestSubstanceA"})
    assert resp.status_code == 503


def test_cdci_local_tsv_loading_and_search(tmp_path: Path) -> None:
    cdci_dir = tmp_path / "cdci"
    cdci_dir.mkdir(parents=True, exist_ok=True)
    (cdci_dir / "release_info.json").write_text(
        json.dumps({"version": "CDCI-2026.01", "release_date": "2026-01-15"}),
        encoding="utf-8",
    )
    (cdci_dir / "branded_medicines.tsv").write_text(
        "cdci_code\tbrand_name\tgeneric_name\tsubstance_name\tdosage_form\tstrength\n"
        "CDCI-001\tSampleIndianBrand 500\tTestSubstanceA 500 mg Tablet\tTestSubstanceA\tTablet\t500 mg\n",
        encoding="utf-8",
    )

    app = create_app(_make_settings(tmp_path, cdci_data_dir=str(cdci_dir)), transport=_mock_transport())
    client = TestClient(app)

    resp = client.get("/api/v1/medicines/search", params={"q": "SampleIndianBrand", "is_ocr": True})
    assert resp.status_code == 200
    results = resp.json()["results"]
    assert any(item["brand_name"] == "SampleIndianBrand 500" for item in results)
    cdci_item = next(item for item in results if item["brand_name"] == "SampleIndianBrand 500")
    assert isinstance(cdci_item["medicine_id"], int)
    assert cdci_item["salts"][0]["name"] == "testsubstancea"
    assert cdci_item["salts"][0]["strength_text"] == "500 mg"


def test_medicine_detail_and_not_found(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    client = TestClient(app)

    ok_resp = client.get("/api/v1/medicines/rxcui:900001")
    assert ok_resp.status_code == 200
    detail = ok_resp.json()
    assert detail["id"] == "rxcui:900001"
    assert detail["fda_label"] is not None
    assert detail["fda_label"]["source_attribution"]["dataset_date"] == "2026-10-15"

    missing_resp = client.get("/api/v1/medicines/rxcui:9999999")
    assert missing_resp.status_code == 404


def test_confirmation_workflow_and_list_management(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    client = TestClient(app)

    reject_resp = client.post(
        "/api/v1/medicines/confirm",
        json={"medicine_id": "rxcui:900001", "confirmed": False},
    )
    assert reject_resp.status_code == 400

    confirm_resp = client.post(
        "/api/v1/medicines/confirm",
        json={"medicine_id": "rxcui:900001", "confirmed": True, "user_dosage_note": "Morning dose"},
    )
    assert confirm_resp.status_code == 201
    assert confirm_resp.json()["id"] == "rxcui:900001"

    list_resp = client.get("/api/v1/medicine-list")
    assert list_resp.status_code == 200
    assert list_resp.json()["total"] == 1

    del_resp = client.delete("/api/v1/medicine-list/rxcui:900001")
    assert del_resp.status_code == 200
    assert client.get("/api/v1/medicine-list").json()["total"] == 0


def test_check_four_states_duplicates_and_unchecked(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    catalog = app.state.container.catalog
    client = TestClient(app)

    med_a1 = catalog.upsert_medicine(
        brand_name="BrandA 500",
        source="test",
        salts=[{"normalized_name": "substancea", "strength_text": "500 mg"}],
    )
    med_a2 = catalog.upsert_medicine(
        brand_name="BrandA 650",
        source="test",
        salts=[{"normalized_name": "substancea", "strength_text": "650 mg"}],
    )
    med_b = catalog.upsert_medicine(
        brand_name="BrandB 10",
        source="test",
        salts=[{"normalized_name": "substanceb", "strength_text": "10 mg"}],
    )
    med_no_salt = catalog.upsert_medicine(brand_name="UnknownStrip", source="test")

    # 1. Without DDI dataset: distinct salts -> grey (never green)
    grey_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_a1["medicine_id"], med_b["medicine_id"]]},
    )
    assert grey_resp.status_code == 200
    grey = grey_resp.json()
    assert grey["overall"] == "grey"
    assert len(grey["unchecked"]) == 2
    assert "safe" not in grey["summary"].lower()

    # 2. Duplicate active ingredient (ADR-001): independent precaution; without DDI dataset stays grey
    dup_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_a1["medicine_id"], med_a2["medicine_id"]]},
    )
    assert dup_resp.status_code == 200
    dup = dup_resp.json()
    assert dup["overall"] == "grey"
    assert len(dup["duplicates"]) == 1
    assert dup["duplicates"][0]["severity"] == "precaution"
    assert dup["duplicates"][0]["salt"] == "substancea"
    assert dup["duplicates"][0]["medicine_ids"] == [med_a1["medicine_id"], med_a2["medicine_id"]]

    # 3. Unknown ID + saltless medicine -> unchecked + grey
    unknown_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_no_salt["medicine_id"], 999999]},
    )
    assert unknown_resp.status_code == 200
    unknown = unknown_resp.json()
    assert unknown["overall"] == "grey"
    assert {u["medicine_id"] for u in unknown["unchecked"]} == {med_no_salt["medicine_id"], 999999}

    # 4. Seed complete DDI dataset metadata + mark salts covered -> green; major interaction -> red
    catalog.upsert_dataset_version(
        dataset_id="ddinter",
        version="2026.11",
        source="Test DDI",
        retrieval_date="2026-11-01",
        metadata={"kind": "ddi", "complete": True},
    )
    s_a = med_a1["salts"][0]["salt_id"]
    s_b = med_b["salts"][0]["salt_id"]
    catalog.mark_salt_ddi_covered(salt_id=s_a, dataset_id="ddinter", source="Test DDI")
    catalog.mark_salt_ddi_covered(salt_id=s_b, dataset_id="ddinter", source="Test DDI")
    green_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_a1["medicine_id"], med_b["medicine_id"]]},
    )
    assert green_resp.status_code == 200
    green = green_resp.json()
    assert green["overall"] == "green"
    assert green["data_version"] == "2026-11-01"
    assert "safe" not in green["summary"].lower()

    catalog.upsert_interaction(
        salt_id_1=s_a,
        salt_id_2=s_b,
        severity="major",
        description="Synthetic major test interaction",
        source="Test DDI",
        source_date="2026-11-01",
    )
    red_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_a1["medicine_id"], med_b["medicine_id"]]},
    )
    assert red_resp.status_code == 200
    red = red_resp.json()
    assert red["overall"] == "red"
    assert len(red["interactions"]) == 1
    assert red["interactions"][0]["severity"] == "major"


def test_check_extended_safety_report_allergies_adverse_effects_and_timing(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    catalog = app.state.container.catalog
    client = TestClient(app)

    catalog.upsert_dataset_version(
        dataset_id="ddinter",
        version="2.0",
        source="DDInter",
        license_reference="CC BY-NC-SA 4.0",
        retrieval_date="2026-11-01",
        metadata={"kind": "ddi", "complete": True},
    )
    med_p = catalog.upsert_medicine(
        brand_name="Crocin 500",
        source="test",
        salts=[{"normalized_name": "paracetamol", "display_name": "Paracetamol", "strength_text": "500 mg"}],
    )
    med_a = catalog.upsert_medicine(
        brand_name="Tylenol 650",
        source="test",
        salts=[{"normalized_name": "acetaminophen", "display_name": "Acetaminophen", "strength_text": "650 mg"}],
    )
    med_no_salt = catalog.upsert_medicine(brand_name="MysteryPack", source="test")

    p_salt_id = med_p["salts"][0]["salt_id"]
    catalog.upsert_salt_alias(
        alias_name="acetaminophen",
        canonical_salt_id=p_salt_id,
        source="WHO INN",
    )
    catalog.upsert_adverse_effect(
        salt_id=p_salt_id,
        reaction_text="Rare hepatotoxicity at high cumulative doses.",
        source="openFDA SPL",
        effect_scope="individual",
        attribution_note="CC0 1.0",
    )
    catalog.upsert_timing_guidance(
        salt_a_id=p_salt_id,
        food_instruction="after_food",
        explanation="May be taken after food if stomach upset occurs.",
        resolves_interaction=False,
        interaction_mechanism="unknown",
        source="openFDA SPL",
    )

    # Alias duplicate + exact allergy match -> red overall, duplicate precaution, adverse effect, timing, attributions
    resp = client.post(
        "/api/v1/check",
        json={
            "medicine_ids": [med_p["medicine_id"], med_a["medicine_id"]],
            "allergies": [{"allergen": "Paracetamol", "reaction": "Rash"}],
            "medicine_details": [
                {
                    "medicine_id": med_p["medicine_id"],
                    "prescribed_dose": "1 tablet",
                    "frequency": "Twice daily",
                    "usual_time": "08:00, 20:00",
                    "food_instruction": "after_food",
                }
            ],
        },
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["overall"] == "red"
    assert len(body["duplicates"]) == 1
    assert body["duplicates"][0]["severity"] == "precaution"
    assert body["duplicates"][0]["salt"] == "paracetamol"
    assert any(c["status"] == "exact_match" for c in body["allergy_conflicts"])
    assert len(body["adverse_effects"]) == 1
    assert len(body["timing_guidance"]) == 1
    assert body["medicines_evaluated"][0]["prescribed_dose"] == "1 tablet"
    assert len(body["attributions"]) >= 1

    # Missing salts with declared allergy -> uncertain allergy -> yellow
    uncertain_resp = client.post(
        "/api/v1/check",
        json={
            "medicine_ids": [med_no_salt["medicine_id"]],
            "allergies": ["Penicillin"],
        },
    )
    assert uncertain_resp.status_code == 200
    uncertain = uncertain_resp.json()
    assert uncertain["overall"] == "yellow"
    assert uncertain["allergy_conflicts"][0]["status"] == "uncertain"


def test_ddi_ingredient_coverage_prevents_false_green(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    catalog = app.state.container.catalog
    client = TestClient(app)

    med_cov1 = catalog.upsert_medicine(
        brand_name="CovOne 100",
        source="test",
        salts=[{"normalized_name": "covone", "strength_text": "100 mg"}],
    )
    med_cov2 = catalog.upsert_medicine(
        brand_name="CovTwo 200",
        source="test",
        salts=[{"normalized_name": "covtwo", "strength_text": "200 mg"}],
    )
    med_cov2_dup = catalog.upsert_medicine(
        brand_name="CovTwoDup 400",
        source="test",
        salts=[{"normalized_name": "covtwo", "strength_text": "400 mg"}],
    )
    med_uncov1 = catalog.upsert_medicine(
        brand_name="UncovOne 10",
        source="test",
        salts=[{"normalized_name": "uncovone", "strength_text": "10 mg"}],
    )
    med_uncov2 = catalog.upsert_medicine(
        brand_name="UncovTwo 20",
        source="test",
        salts=[{"normalized_name": "uncovtwo", "strength_text": "20 mg"}],
    )

    # Empty DDI dataset -> grey
    empty_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_cov1["medicine_id"], med_cov2["medicine_id"]]},
    )
    assert empty_resp.json()["overall"] == "grey"

    # Partial dataset with dataset_versions record (no complete=True AND no covered salts) -> grey
    catalog.upsert_dataset_version(
        dataset_id="ddinter",
        version="2.0",
        source="DDInter",
        metadata={"kind": "ddi", "complete": False},
    )
    partial_uncov = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_cov1["medicine_id"], med_cov2["medicine_id"]]},
    )
    assert partial_uncov.json()["overall"] == "grey"
    assert len(partial_uncov.json()["unchecked"]) == 2

    # Mark covone and covtwo covered, but dataset is still NOT marked complete=True -> still grey!
    catalog.mark_salt_ddi_covered(salt_id=med_cov1["salts"][0]["salt_id"])
    catalog.mark_salt_ddi_covered(salt_id=med_cov2["salts"][0]["salt_id"])
    incomplete_dataset_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_cov1["medicine_id"], med_cov2["medicine_id"]]},
    )
    assert incomplete_dataset_resp.json()["overall"] == "grey"

    # Now mark dataset complete=True -> both covered -> green
    catalog.upsert_dataset_version(
        dataset_id="ddinter",
        version="2.0",
        source="DDInter",
        metadata={"kind": "ddi", "complete": True},
    )
    both_cov = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_cov1["medicine_id"], med_cov2["medicine_id"]]},
    )
    assert both_cov.json()["overall"] == "green"

    # First uncovered + second covered -> grey
    first_uncov = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_uncov1["medicine_id"], med_cov2["medicine_id"]]},
    )
    assert first_uncov.json()["overall"] == "grey"

    # First covered + second uncovered -> grey
    second_uncov = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_cov1["medicine_id"], med_uncov2["medicine_id"]]},
    )
    assert second_uncov.json()["overall"] == "grey"

    # Both uncovered -> grey
    both_uncov = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_uncov1["medicine_id"], med_uncov2["medicine_id"]]},
    )
    assert both_uncov.json()["overall"] == "grey"

    # Mixture of covered clean pair + uncovered medicine -> never green (grey)
    mixed = client.post(
        "/api/v1/check",
        json={
            "medicine_ids": [
                med_cov1["medicine_id"],
                med_cov2["medicine_id"],
                med_uncov1["medicine_id"],
            ]
        },
    )
    assert mixed.json()["overall"] == "grey"

    # Duplicate ingredient + incomplete DDI coverage -> ADR-001 precaution + grey (never green/yellow/red)
    dup_uncov = client.post(
        "/api/v1/check",
        json={
            "medicine_ids": [
                med_cov2["medicine_id"],
                med_cov2_dup["medicine_id"],
                med_uncov1["medicine_id"],
            ]
        },
    )
    dup_body = dup_uncov.json()
    assert dup_body["overall"] == "grey"
    assert len(dup_body["duplicates"]) == 1
    assert dup_body["duplicates"][0]["severity"] == "precaution"


def test_allergy_matching_consistency_and_unknown_allergens(tmp_path: Path) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    catalog = app.state.container.catalog
    client = TestClient(app)

    catalog.upsert_dataset_version(
        dataset_id="ddinter",
        version="2.0",
        source="DDInter",
        metadata={"kind": "ddi", "complete": True},
    )
    med_p = catalog.upsert_medicine(
        brand_name="Crocin 500",
        source="test",
        salts=[{"normalized_name": "paracetamol", "strength_text": "500 mg"}],
    )
    p_salt_id = med_p["salts"][0]["salt_id"]
    catalog.mark_salt_ddi_covered(salt_id=p_salt_id)
    catalog.upsert_salt_alias(
        alias_name="acetaminophen",
        canonical_salt_id=p_salt_id,
        source="WHO INN",
    )

    # Explicit alias allergy -> exact_match (red)
    alias_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_p["medicine_id"]], "allergies": ["Acetaminophen"]},
    )
    alias_body = alias_resp.json()
    assert alias_body["overall"] == "red"
    assert alias_body["allergy_conflicts"][0]["status"] == "exact_match"
    assert any("unmapped excipients" in p.lower() for p in alias_body["precautions"])

    # Unknown allergen -> uncertain (yellow), never silently treated as no conflict
    unknown_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_p["medicine_id"]], "allergies": ["Sulfa"]},
    )
    unknown_body = unknown_resp.json()
    assert unknown_body["overall"] == "yellow"
    assert unknown_body["allergy_conflicts"][0]["status"] == "uncertain"
    assert any("unmapped excipients" in p.lower() for p in unknown_body["precautions"])


def test_ddi_coverage_single_med_multi_salt_alias_and_db_failure(
    tmp_path: Path,
    monkeypatch: object,
) -> None:
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    catalog = app.state.container.catalog
    client = TestClient(app)

    catalog.upsert_dataset_version(
        dataset_id="ddinter",
        version="2.0",
        source="DDInter",
        metadata={"kind": "ddi", "complete": True},
    )
    med_cov = catalog.upsert_medicine(
        brand_name="CovSingle 500",
        source="test",
        salts=[{"normalized_name": "covsingle", "strength_text": "500 mg"}],
    )
    cov_salt_id = med_cov["salts"][0]["salt_id"]
    catalog.mark_salt_ddi_covered(salt_id=cov_salt_id)

    med_uncov = catalog.upsert_medicine(
        brand_name="UncovSingle 100",
        source="test",
        salts=[{"normalized_name": "uncovsingle", "strength_text": "100 mg"}],
    )

    # 1. Single medicine: covered -> green, uncovered -> grey
    assert (
        client.post("/api/v1/check", json={"medicine_ids": [med_cov["medicine_id"]]}).json()["overall"]
        == "green"
    )
    assert (
        client.post("/api/v1/check", json={"medicine_ids": [med_uncov["medicine_id"]]}).json()["overall"]
        == "grey"
    )

    # 2. Multi-salt medicine where Salt A is covered and Salt B is uncovered -> grey
    med_combo = catalog.upsert_medicine(
        brand_name="ComboMed",
        source="test",
        salts=[
            {"normalized_name": "covsingle", "strength_text": "500 mg"},
            {"normalized_name": "uncovsingle", "strength_text": "100 mg"},
        ],
    )
    assert (
        client.post(
            "/api/v1/check",
            json={"medicine_ids": [med_cov["medicine_id"], med_combo["medicine_id"]]},
        ).json()["overall"]
        == "grey"
    )

    # 3. Alias-resolved coverage: med_alias has 'cov_alias' -> 'covsingle' (covered) + med_cov2 (covered) -> green
    med_cov2 = catalog.upsert_medicine(
        brand_name="CovTwo 50",
        source="test",
        salts=[{"normalized_name": "covtwo", "strength_text": "50 mg"}],
    )
    catalog.mark_salt_ddi_covered(salt_id=med_cov2["salts"][0]["salt_id"])
    med_alias = catalog.upsert_medicine(
        brand_name="AliasBrand 500",
        source="test",
        salts=[{"normalized_name": "cov_alias", "strength_text": "500 mg"}],
    )
    catalog.upsert_salt_alias(
        alias_name="cov_alias",
        canonical_salt_id=cov_salt_id,
        source="WHO INN",
    )
    assert (
        client.post(
            "/api/v1/check",
            json={"medicine_ids": [med_alias["medicine_id"], med_cov2["medicine_id"]]},
        ).json()["overall"]
        == "green"
    )

    # 4. DB failure on get_ddi_covered_salt_ids fails closed -> grey (never green)
    def _boom() -> set[int]:
        raise sqlite3.OperationalError("simulated coverage table error")

    monkeypatch.setattr(catalog, "get_ddi_covered_salt_ids", _boom)  # type: ignore[attr-defined]
    fail_resp = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_cov["medicine_id"], med_cov2["medicine_id"]]},
    )
    assert fail_resp.status_code == 200
    assert fail_resp.json()["overall"] == "grey"


def test_top_level_strength_for_single_combo_null_and_missing_salts(tmp_path: Path) -> None:
    """Phase 2.2D.1: only single-ingredient medicines with non-null strength expose top-level strength."""
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    catalog = app.state.container.catalog
    client = TestClient(app)

    records = {
        42174: {
            "medicine_id": 42174,
            "brand_name": "Dolo 650 mg oral tablet",
            "generic_name": "Acetaminophen 650 mg oral tablet",
            "dosage_form": "Oral tablet",
            "supplier_name": "Micro Labs Limited",
            "cdci_brand_id": "1148541000189109",
            "source": "NRCeS Common Drug Codes for India (CDCI)",
            "salts": [{"salt_id": 9, "normalized_name": "acetaminophen", "display_name": "Acetaminophen", "strength_text": "650 mg"}],
        },
        82361: {
            "medicine_id": 82361,
            "brand_name": "Crocin 500 mg oral tablet",
            "generic_name": "Acetaminophen 500 mg oral tablet",
            "dosage_form": "Oral tablet",
            "supplier_name": "Glaxosmithkline Asia Private Limited",
            "cdci_brand_id": "660521000189109",
            "source": "NRCeS Common Drug Codes for India (CDCI)",
            "salts": [{"salt_id": 9, "normalized_name": "acetaminophen", "display_name": "Acetaminophen", "strength_text": "500 mg"}],
        },
        3: {
            "medicine_id": 3,
            "brand_name": "Flucret 30 mg + 4 mg + 500 mg + 10 mg oral tablet",
            "generic_name": "Acetaminophen 500 mg and caffeine 30 mg and chlorpheniramine maleate 4 mg and phenylephrine hydrochloride 10 mg oral tablet",
            "dosage_form": "Oral tablet",
            "supplier_name": "Test Pharma",
            "cdci_brand_id": "2834091000189105",
            "source": "NRCeS Common Drug Codes for India (CDCI)",
            "salts": [
                {"salt_id": 1, "normalized_name": "acetaminophen", "display_name": "Acetaminophen", "strength_text": "500 mg"},
                {"salt_id": 2, "normalized_name": "caffeine", "display_name": "Caffeine", "strength_text": "30 mg"},
                {"salt_id": 3, "normalized_name": "chlorpheniramine maleate", "display_name": "Chlorpheniramine maleate", "strength_text": "4 mg"},
                {"salt_id": 4, "normalized_name": "phenylephrine hydrochloride", "display_name": "Phenylephrine hydrochloride", "strength_text": "10 mg"},
            ],
        },
        9001: {
            "medicine_id": 9001,
            "brand_name": "ComboPartial oral drops",
            "generic_name": "Fennel oil and simethicone 40 mg/1 mL oral drops",
            "dosage_form": "Oral drops",
            "supplier_name": "Test Pharma",
            "cdci_brand_id": "9001",
            "source": "NRCeS Common Drug Codes for India (CDCI)",
            "salts": [
                {"salt_id": 10, "normalized_name": "simethicone", "display_name": "Simethicone", "strength_text": "40 mg/1 mL"},
                {"salt_id": 11, "normalized_name": "fennel oil", "display_name": "Fennel oil", "strength_text": None},
            ],
        },
        9002: {
            "medicine_id": 9002,
            "brand_name": "MissingSalts 100 mg tablet",
            "generic_name": "MissingSalts 100 mg tablet",
            "dosage_form": "Oral tablet",
            "supplier_name": "Test Pharma",
            "cdci_brand_id": "9002",
            "source": "NRCeS Common Drug Codes for India (CDCI)",
            "salts": [],
        },
        9003: {
            "medicine_id": 9003,
            "brand_name": "SingleNull 100 mg capsule",
            "generic_name": "Pentosan polysulfate sodium 100 mg oral capsule",
            "dosage_form": "Oral capsule",
            "supplier_name": "Test Pharma",
            "cdci_brand_id": "9003",
            "source": "NRCeS Common Drug Codes for India (CDCI)",
            "salts": [{"salt_id": 12, "normalized_name": "pentosan polysulphate sodium", "display_name": "Pentosan polysulphate sodium", "strength_text": None}],
        },
    }

    catalog.get_medicine_by_id = lambda mid: records.get(mid)  # type: ignore[method-assign]

    expected_cases = [
        (42174, "650 mg", [("Acetaminophen", "650 mg")]),
        (82361, "500 mg", [("Acetaminophen", "500 mg")]),
        (
            3,
            None,
            [
                ("Acetaminophen", "500 mg"),
                ("Caffeine", "30 mg"),
                ("Chlorpheniramine maleate", "4 mg"),
                ("Phenylephrine hydrochloride", "10 mg"),
            ],
        ),
        (9001, None, [("Simethicone", "40 mg/1 mL"), ("Fennel oil", None)]),
        (9002, None, []),
        (9003, None, [("Pentosan polysulphate sodium", None)]),
    ]

    for mid, expected_top, expected_ings in expected_cases:
        detail = client.get(f"/api/v1/medicines/{mid}")
        assert detail.status_code == 200
        d_body = detail.json()
        assert d_body["strength"] == expected_top
        assert [(i["name"], i["strength"]) for i in d_body["active_ingredients"]] == expected_ings

        confirm = client.post("/api/v1/medicines/confirm", json={"medicine_id": str(mid), "confirmed": True})
        assert confirm.status_code == 201
        c_body = confirm.json()
        assert c_body["strength"] == expected_top
        assert [(i["name"], i["strength"]) for i in c_body["active_ingredients"]] == expected_ings


def test_partial_ddi_mode_fallback_ordering_multi_med_and_outage(tmp_path: Path) -> None:
    """Phase 3.2: partial-DDI mode supports canonical + raw-ID fallback, reversed order, multi-med, grey, and 503."""
    app = create_app(_make_settings(tmp_path), transport=_mock_transport())
    catalog = app.state.container.catalog
    client = TestClient(app)

    # Partial DDI dataset (complete=False)
    catalog.upsert_dataset_version(
        dataset_id="onc_hp_ddi",
        version="2012.1",
        source="ONC_HP_DDI",
        metadata={"kind": "ddi", "complete": False},
    )

    med_asp = catalog.upsert_medicine(
        brand_name="AspMed",
        source="test",
        salts=[{"normalized_name": "aspirin", "strength_text": "75 mg"}],
    )
    med_mtx = catalog.upsert_medicine(
        brand_name="MtxMed",
        source="test",
        salts=[{"normalized_name": "methotrexate", "strength_text": "10 mg"}],
    )
    med_clop_salt = catalog.upsert_medicine(
        brand_name="ClopBisMed",
        source="test",
        salts=[{"normalized_name": "clopidogrel bisulfate", "strength_text": "75 mg"}],
    )
    med_clop_base = catalog.upsert_medicine(
        brand_name="ClopBaseMed",
        source="test",
        salts=[{"normalized_name": "clopidogrel", "strength_text": "75 mg"}],
    )
    med_ome = catalog.upsert_medicine(
        brand_name="OmeMed",
        source="test",
        salts=[{"normalized_name": "omeprazole", "strength_text": "20 mg"}],
    )
    med_raw_a = catalog.upsert_medicine(
        brand_name="RawAliasMed",
        source="test",
        salts=[{"normalized_name": "raw_salt_alias", "strength_text": "5 mg"}],
    )
    med_raw_canon = catalog.upsert_medicine(
        brand_name="CanonMed",
        source="test",
        salts=[{"normalized_name": "canon_salt", "strength_text": "5 mg"}],
    )
    med_raw_b = catalog.upsert_medicine(
        brand_name="RawPartnerMed",
        source="test",
        salts=[{"normalized_name": "raw_partner", "strength_text": "10 mg"}],
    )
    med_safe_a = catalog.upsert_medicine(
        brand_name="UncovA",
        source="test",
        salts=[{"normalized_name": "uncova", "strength_text": "500 mg"}],
    )
    med_safe_b = catalog.upsert_medicine(
        brand_name="UncovB",
        source="test",
        salts=[{"normalized_name": "uncovb", "strength_text": "100 mg"}],
    )

    # Alias clopidogrel bisulfate -> clopidogrel (canonical lookup)
    catalog.upsert_salt_alias(
        alias_name="clopidogrel bisulfate",
        canonical_salt_id=med_clop_base["salts"][0]["salt_id"],
        source="CDCI",
    )
    # Alias raw_salt_alias -> canon_salt, while DDI is stored under raw_salt_alias ID (raw-ID fallback)
    catalog.upsert_salt_alias(
        alias_name="raw_salt_alias",
        canonical_salt_id=med_raw_canon["salts"][0]["salt_id"],
        source="CDCI",
    )

    # Seed major (aspirin + methotrexate), moderate (clopidogrel + omeprazole), and raw-ID moderate (raw_salt_alias + raw_partner)
    catalog.upsert_interaction(
        salt_id_1=med_asp["salts"][0]["salt_id"],
        salt_id_2=med_mtx["salts"][0]["salt_id"],
        severity="major",
        description="Major salicylate-methotrexate interaction.",
        source="ONC_HP_DDI",
    )
    catalog.upsert_interaction(
        salt_id_1=med_clop_base["salts"][0]["salt_id"],
        salt_id_2=med_ome["salts"][0]["salt_id"],
        severity="moderate",
        description="Moderate clopidogrel-omeprazole interaction.",
        source="ONC_HP_DDI",
    )
    catalog.upsert_interaction(
        salt_id_1=med_raw_a["salts"][0]["salt_id"],
        salt_id_2=med_raw_b["salts"][0]["salt_id"],
        severity="moderate",
        description="Moderate raw-ID fallback interaction.",
        source="ONC_HP_DDI",
    )

    # 1. Canonical lookup in partial mode (moderate -> yellow) + reversed order
    r_mod = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_ome["medicine_id"], med_clop_salt["medicine_id"]]},
    )
    assert r_mod.status_code == 200
    assert r_mod.json()["overall"] == "yellow"
    assert len(r_mod.json()["interactions"]) == 1
    assert r_mod.json()["interactions"][0]["severity"] == "moderate"

    # 2. Original (id_a, id_b) fallback in partial mode, both forward and reversed order
    for pair in ([med_raw_a["medicine_id"], med_raw_b["medicine_id"]], [med_raw_b["medicine_id"], med_raw_a["medicine_id"]]):
        r_fb = client.post("/api/v1/check", json={"medicine_ids": pair})
        assert r_fb.status_code == 200
        assert r_fb.json()["overall"] == "yellow"
        assert len(r_fb.json()["interactions"]) == 1
        assert r_fb.json()["interactions"][0]["description"] == "Moderate raw-ID fallback interaction."

    # 3. Multi-medicine: major + moderate + duplicate precaution -> red
    r_multi = client.post(
        "/api/v1/check",
        json={
            "medicine_ids": [
                med_mtx["medicine_id"],
                med_asp["medicine_id"],
                med_clop_salt["medicine_id"],
                med_clop_base["medicine_id"],
                med_ome["medicine_id"],
            ]
        },
    )
    assert r_multi.status_code == 200
    multi_body = r_multi.json()
    assert multi_body["overall"] == "red"
    assert len(multi_body["interactions"]) == 3  # asp+mtx, clop_salt+ome, clop_base+ome
    assert any(d["salt"] == "clopidogrel" for d in multi_body["duplicates"])
    assert len(multi_body["unchecked"]) == 5

    # 4. Partial coverage with no known DDI -> grey (never green)
    r_grey = client.post(
        "/api/v1/check",
        json={"medicine_ids": [med_safe_a["medicine_id"], med_safe_b["medicine_id"]]},
    )
    assert r_grey.status_code == 200
    assert r_grey.json()["overall"] == "grey"

    # 5. Database connection failure -> HTTP 503
    def _db_down(_mid: int):
        raise ConnectionError("PostgreSQL catalog unavailable.")

    catalog.get_medicine_by_id = _db_down  # type: ignore[method-assign]
    r_503 = client.post("/api/v1/check", json={"medicine_ids": [1, 2]})
    assert r_503.status_code == 503
