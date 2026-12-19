"""Tests for the normalized SQLite catalog schema, integrity rules, and cache coexistence."""

from __future__ import annotations

import sqlite3
from pathlib import Path

import pytest

from app.core.cache import SQLiteCache
from app.core.catalog_repository import CatalogRepository


def test_database_initialization_and_empty_state(tmp_path: Path) -> None:
    db_path = tmp_path / "pillsafe_test.db"
    repo = CatalogRepository(db_path)
    repo_reinit = CatalogRepository(db_path)

    assert repo.get_medicine_by_id(1) is None
    assert repo.get_salt_by_id(1) is None
    assert repo.get_salt_by_name("paracetamol") is None
    assert repo.get_interaction_by_salt_pair(1, 2) is None
    assert repo_reinit.get_dataset_version("nonexistent") is None
    assert repo_reinit.list_dataset_versions() == []


def test_stable_integer_ids_and_unique_salt_constraints(tmp_path: Path) -> None:
    db_path = tmp_path / "pillsafe_test.db"
    repo = CatalogRepository(db_path)

    salt_a = repo.create_or_get_salt(normalized_name="  SubstanceA ", display_name="SubstanceA")
    salt_a_dup = repo.create_or_get_salt(normalized_name="substancea", display_name="SubstanceA Alt")
    salt_b = repo.create_or_get_salt(normalized_name="substanceb", display_name="SubstanceB")

    assert isinstance(salt_a["salt_id"], int)
    assert salt_a_dup["salt_id"] == salt_a["salt_id"]
    assert salt_b["salt_id"] != salt_a["salt_id"]

    med = repo.upsert_medicine(
        brand_name="BrandAlpha 500",
        source="test_source",
        external_source="cdci",
        external_id="CDCI-TEST-1",
    )
    med_reimported = repo.upsert_medicine(
        brand_name="BrandAlpha 500 Updated",
        source="test_source",
        external_source="cdci",
        external_id="CDCI-TEST-1",
    )
    assert isinstance(med["medicine_id"], int)
    assert med_reimported["medicine_id"] == med["medicine_id"]
    assert med_reimported["brand_name"] == "BrandAlpha 500 Updated"


def test_medicine_salt_relationships_and_foreign_keys(tmp_path: Path) -> None:
    db_path = tmp_path / "pillsafe_test.db"
    repo = CatalogRepository(db_path)

    med = repo.upsert_medicine(
        brand_name="ComboBrand",
        generic_name="SubstanceA + SubstanceB",
        dosage_form="Tablet",
        source="test_source",
        salts=[
            {"normalized_name": "substancea", "display_name": "SubstanceA", "strength_text": "500 mg"},
            {"normalized_name": "substanceb", "display_name": "SubstanceB", "strength_text": "10 mg"},
        ],
    )
    fetched = repo.get_medicine_by_id(med["medicine_id"])
    assert fetched is not None
    assert len(fetched["salts"]) == 2
    assert {s["normalized_name"] for s in fetched["salts"]} == {"substancea", "substanceb"}

    with pytest.raises(sqlite3.IntegrityError):
        repo.link_medicine_salt(medicine_id=999999, salt_id=fetched["salts"][0]["salt_id"])
    with pytest.raises(sqlite3.IntegrityError):
        repo.link_medicine_salt(medicine_id=med["medicine_id"], salt_id=999999)


def test_unordered_interaction_lookup_and_duplicate_or_self_pair_prevention(tmp_path: Path) -> None:
    db_path = tmp_path / "pillsafe_test.db"
    repo = CatalogRepository(db_path)

    s1 = repo.create_or_get_salt(normalized_name="salt_one")
    s2 = repo.create_or_get_salt(normalized_name="salt_two")

    with pytest.raises(ValueError):
        repo.upsert_interaction(
            salt_id_1=s1["salt_id"],
            salt_id_2=s1["salt_id"],
            severity="major",
            description="Self pair",
            source="test_source",
        )
    assert repo.get_interaction_by_salt_pair(s1["salt_id"], s1["salt_id"]) is None

    created = repo.upsert_interaction(
        salt_id_1=s2["salt_id"],
        salt_id_2=s1["salt_id"],
        severity="moderate",
        description="Synthetic test pair record",
        source="test_source",
        source_date="2026-01-01",
        dataset_version="test-v1",
    )
    assert created["salt_a_id"] < created["salt_b_id"]

    found_forward = repo.get_interaction_by_salt_pair(s1["salt_id"], s2["salt_id"])
    found_reverse = repo.get_interaction_by_salt_pair(s2["salt_id"], s1["salt_id"])
    assert found_forward == found_reverse
    assert found_forward is not None
    assert found_forward["interaction_id"] == created["interaction_id"]

    with repo._connect() as conn:
        with pytest.raises(sqlite3.IntegrityError):
            conn.execute(
                """
                INSERT INTO interactions (salt_a_id, salt_b_id, severity, description, source)
                VALUES (?, ?, 'minor', 'Reversed dup', 'test_source')
                """,
                (max(s1["salt_id"], s2["salt_id"]), min(s1["salt_id"], s2["salt_id"])),
            )


def test_transaction_rollback_on_multi_table_write_failure(tmp_path: Path) -> None:
    db_path = tmp_path / "pillsafe_test.db"
    repo = CatalogRepository(db_path)

    with pytest.raises(ValueError):
        repo.upsert_medicine(
            brand_name="ShouldRollbackMed",
            source="test_source",
            salts=[
                {"normalized_name": "valid_salt"},
                {"normalized_name": "   "},
            ],
        )

    assert repo.get_salt_by_name("valid_salt") is None
    with repo._connect() as conn:
        count = conn.execute("SELECT COUNT(*) FROM medicines").fetchone()[0]
        assert count == 0


def test_dataset_version_metadata_and_existing_cache_preservation(tmp_path: Path) -> None:
    db_path = tmp_path / "shared_cache.db"
    cache = SQLiteCache(db_path)
    cache.set_cached("rxnorm:test", source="rxnorm", payload={"ok": True}, ttl_seconds=600)

    repo = CatalogRepository(db_path)
    ds = repo.upsert_dataset_version(
        dataset_id="test_dataset",
        version="2026.11",
        source="Test Source",
        license_reference="Test License",
        retrieval_date="2026-11-26",
        record_count=42,
        metadata={"notes": "unit test"},
    )
    assert ds["dataset_id"] == "test_dataset"
    assert repo.get_dataset_version("test_dataset") == ds
    assert len(repo.list_dataset_versions()) == 1

    cached = cache.get_cached("rxnorm:test")
    assert cached is not None
    assert cached["payload"] == {"ok": True}


def test_salt_aliases_adverse_effects_and_timing_guidance(tmp_path: Path) -> None:
    repo = CatalogRepository(tmp_path / "catalog.db")
    paracetamol = repo.create_or_get_salt(
        normalized_name="paracetamol",
        display_name="Paracetamol",
    )
    ibuprofen = repo.create_or_get_salt(
        normalized_name="ibuprofen",
        display_name="Ibuprofen",
    )

    repo.upsert_salt_alias(
        alias_name="Acetaminophen",
        canonical_salt_id=paracetamol["salt_id"],
        source="WHO INN",
    )
    resolved = repo.resolve_salt_by_name_or_alias("ACETAMINOPHEN")
    assert resolved is not None
    assert resolved["salt_id"] == paracetamol["salt_id"]
    assert repo.resolve_salt_by_name_or_alias("acetaminophen-typo") is None

    repo.upsert_adverse_effect(
        salt_id=ibuprofen["salt_id"],
        reaction_text="Gastrointestinal irritation",
        source="openFDA SPL",
        effect_scope="individual",
        attribution_note="CC0 1.0",
    )
    effects = repo.get_adverse_effects_for_salt(ibuprofen["salt_id"])
    assert len(effects) == 1
    assert effects[0]["reaction_text"] == "Gastrointestinal irritation"

    repo.upsert_timing_guidance(
        salt_a_id=ibuprofen["salt_id"],
        salt_b_id=paracetamol["salt_id"],
        separation_minutes=None,
        food_instruction="after_food",
        explanation="Take ibuprofen after food to reduce stomach upset.",
        resolves_interaction=False,
        interaction_mechanism="systemic",
        source="openFDA SPL",
    )
    guidance = repo.get_timing_guidance_for_salts(
        [paracetamol["salt_id"], ibuprofen["salt_id"]]
    )
    assert len(guidance) == 1
    assert guidance[0]["salt_a_id"] < guidance[0]["salt_b_id"]
    assert guidance[0]["resolves_interaction"] == 0
    assert guidance[0]["interaction_mechanism"] == "systemic"
