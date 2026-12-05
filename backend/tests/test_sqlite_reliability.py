"""Regression tests for SQLite connection closure, shared locking, and rollback."""

from __future__ import annotations

import sqlite3
from pathlib import Path

import pytest

from app.core.cache import SQLiteCache
from app.core.catalog_repository import CatalogRepository


def _recording_factory(opened: list[sqlite3.Connection]):
    def factory(path: str) -> sqlite3.Connection:
        conn = sqlite3.connect(path, timeout=30.0, check_same_thread=False)
        opened.append(conn)
        return conn

    return factory


def _is_closed(conn: sqlite3.Connection) -> bool:
    try:
        conn.execute("SELECT 1")
        return False
    except sqlite3.ProgrammingError:
        return True


def test_connections_closed_after_successful_operations(tmp_path: Path) -> None:
    db_path = tmp_path / "close_ok.db"
    cache_conns: list[sqlite3.Connection] = []
    catalog_conns: list[sqlite3.Connection] = []

    cache = SQLiteCache(db_path, connection_factory=_recording_factory(cache_conns))
    catalog = CatalogRepository(db_path, connection_factory=_recording_factory(catalog_conns))

    cache.set_cached("k1", source="rxnorm", payload={"v": 1}, ttl_seconds=60)
    assert cache.get_cached("k1") is not None
    catalog.upsert_medicine(
        brand_name="TestMed",
        source="test",
        salts=[{"normalized_name": "test_salt"}],
    )

    assert len(cache_conns) >= 3
    assert len(catalog_conns) >= 3
    assert all(_is_closed(c) for c in cache_conns)
    assert all(_is_closed(c) for c in catalog_conns)


def test_connections_closed_after_exceptions(tmp_path: Path) -> None:
    db_path = tmp_path / "close_err.db"
    catalog_conns: list[sqlite3.Connection] = []
    catalog = CatalogRepository(db_path, connection_factory=_recording_factory(catalog_conns))

    with pytest.raises(sqlite3.IntegrityError):
        catalog.link_medicine_salt(medicine_id=999999, salt_id=888888)

    with pytest.raises(ValueError):
        catalog.upsert_medicine(
            brand_name="BadMed",
            source="test",
            salts=[{"normalized_name": "ok_salt"}, {"normalized_name": "  "}],
        )

    assert len(catalog_conns) >= 3
    assert all(_is_closed(c) for c in catalog_conns)


def test_foreign_keys_enabled_on_new_catalog_connections(tmp_path: Path) -> None:
    db_path = tmp_path / "fk_check.db"
    catalog_conns: list[sqlite3.Connection] = []
    catalog = CatalogRepository(db_path, connection_factory=_recording_factory(catalog_conns))

    with catalog._connect() as conn:
        fk_enabled = conn.execute("PRAGMA foreign_keys;").fetchone()[0]
        assert fk_enabled == 1

    assert all(_is_closed(c) for c in catalog_conns)


def test_shared_write_coordination_for_same_path_and_isolated_for_different_paths(
    tmp_path: Path,
) -> None:
    db_a = tmp_path / "shared.db"
    db_b = tmp_path / "other.db"

    cache_a = SQLiteCache(db_a)
    catalog_a = CatalogRepository(db_a)
    catalog_b = CatalogRepository(db_b)

    assert cache_a.lock is catalog_a.lock
    assert cache_a.lock is not catalog_b.lock


def test_existing_cache_data_survives_catalog_init_and_writes(tmp_path: Path) -> None:
    db_path = tmp_path / "preserve.db"
    cache = SQLiteCache(db_path)
    cache.set_cached("rxnorm:keep", source="rxnorm", payload={"kept": True}, ttl_seconds=600)

    catalog = CatalogRepository(db_path)
    med = catalog.upsert_medicine(
        brand_name="PreservedMed",
        source="test",
        salts=[{"normalized_name": "preserved_salt"}],
    )
    assert catalog.get_medicine_by_id(med["medicine_id"]) is not None

    cached = cache.get_cached("rxnorm:keep")
    assert cached is not None
    assert cached["payload"] == {"kept": True}


def test_transaction_rollback_preserves_clean_state(tmp_path: Path) -> None:
    db_path = tmp_path / "rollback.db"
    catalog = CatalogRepository(db_path)

    with pytest.raises(ValueError):
        catalog.upsert_medicine(
            brand_name="RollbackMed",
            source="test",
            salts=[{"normalized_name": "temp_salt"}, {"normalized_name": ""}],
        )

    assert catalog.get_salt_by_name("temp_salt") is None
    assert catalog.get_medicine_by_id(1) is None
