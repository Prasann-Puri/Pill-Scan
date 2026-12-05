"""Normalized SQLite catalog repository for medicines, salts, interactions, and dataset versions."""

from __future__ import annotations

import json
import re
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterator

from rapidfuzz import fuzz

from app.core.sqlite_db import ConnectionFactory, SqliteDatabase


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _normalize_text(value: str) -> str:
    return re.sub(r"\s+", " ", value.strip().lower())


class CatalogRepository:
    """Thread-safe SQLite repository for the normalized PillSafe medicine catalog."""

    def __init__(
        self,
        db_path: Path,
        *,
        connection_factory: ConnectionFactory | None = None,
    ) -> None:
        self.db_path = db_path
        self._db = SqliteDatabase(
            db_path,
            foreign_keys=True,
            connection_factory=connection_factory,
        )
        self.lock = self._db.lock
        self._init_db()

    @contextmanager
    def _connect(self) -> Iterator[sqlite3.Connection]:
        with self._db.connection() as conn:
            yield conn

    def _init_db(self) -> None:
        with self._connect() as conn:
            conn.execute("PRAGMA journal_mode=WAL;")
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS medicines (
                    medicine_id INTEGER PRIMARY KEY AUTOINCREMENT,
                    brand_name TEXT NOT NULL,
                    normalized_brand_name TEXT NOT NULL,
                    generic_name TEXT,
                    dosage_form TEXT,
                    external_source TEXT,
                    external_id TEXT,
                    source TEXT NOT NULL,
                    source_date TEXT,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                """
            )
            conn.execute(
                """
                CREATE UNIQUE INDEX IF NOT EXISTS idx_medicines_external_unique
                ON medicines (external_source, external_id)
                WHERE external_source IS NOT NULL AND external_id IS NOT NULL;
                """
            )
            conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_medicines_brand_norm
                ON medicines (normalized_brand_name);
                """
            )
            conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_medicines_external_id
                ON medicines (external_id);
                """
            )

            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS salts (
                    salt_id INTEGER PRIMARY KEY AUTOINCREMENT,
                    normalized_name TEXT NOT NULL UNIQUE,
                    display_name TEXT NOT NULL
                );
                """
            )
            conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_salts_normalized_name
                ON salts (normalized_name);
                """
            )

            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS medicine_salts (
                    medicine_id INTEGER NOT NULL,
                    salt_id INTEGER NOT NULL,
                    strength_text TEXT,
                    PRIMARY KEY (medicine_id, salt_id),
                    FOREIGN KEY (medicine_id) REFERENCES medicines (medicine_id) ON DELETE CASCADE,
                    FOREIGN KEY (salt_id) REFERENCES salts (salt_id) ON DELETE CASCADE
                );
                """
            )
            conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_medicine_salts_salt_id
                ON medicine_salts (salt_id);
                """
            )

            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS interactions (
                    interaction_id INTEGER PRIMARY KEY AUTOINCREMENT,
                    salt_a_id INTEGER NOT NULL,
                    salt_b_id INTEGER NOT NULL,
                    severity TEXT NOT NULL,
                    description TEXT NOT NULL,
                    source TEXT NOT NULL,
                    source_date TEXT,
                    dataset_version TEXT,
                    verification_metadata_json TEXT NOT NULL DEFAULT '{}',
                    CHECK (salt_a_id < salt_b_id),
                    UNIQUE (salt_a_id, salt_b_id),
                    FOREIGN KEY (salt_a_id) REFERENCES salts (salt_id) ON DELETE CASCADE,
                    FOREIGN KEY (salt_b_id) REFERENCES salts (salt_id) ON DELETE CASCADE
                );
                """
            )
            conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_interactions_pair
                ON interactions (salt_a_id, salt_b_id);
                """
            )

            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS dataset_versions (
                    dataset_id TEXT PRIMARY KEY,
                    version TEXT NOT NULL,
                    source TEXT NOT NULL,
                    license_reference TEXT,
                    retrieval_date TEXT,
                    import_date TEXT NOT NULL,
                    record_count INTEGER NOT NULL DEFAULT 0 CHECK (record_count >= 0),
                    metadata_json TEXT NOT NULL DEFAULT '{}'
                );
                """
            )

    def create_or_get_salt(
        self,
        *,
        normalized_name: str,
        display_name: str | None = None,
    ) -> dict[str, Any]:
        """Insert a salt if absent or return the existing row with its stable salt_id."""
        norm = _normalize_text(normalized_name)
        if not norm:
            raise ValueError("Salt normalized_name must not be empty.")
        disp = (display_name or normalized_name).strip() or norm

        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO salts (normalized_name, display_name)
                VALUES (?, ?)
                ON CONFLICT(normalized_name) DO NOTHING
                """,
                (norm, disp),
            )
            row = conn.execute(
                "SELECT salt_id, normalized_name, display_name FROM salts WHERE normalized_name = ?",
                (norm,),
            ).fetchone()
            assert row is not None
            return dict(row)

    def get_salt_by_id(self, salt_id: int) -> dict[str, Any] | None:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT salt_id, normalized_name, display_name FROM salts WHERE salt_id = ?",
                (salt_id,),
            ).fetchone()
            return dict(row) if row else None

    def get_salt_by_name(self, normalized_name: str) -> dict[str, Any] | None:
        norm = _normalize_text(normalized_name)
        if not norm:
            return None
        with self._connect() as conn:
            row = conn.execute(
                "SELECT salt_id, normalized_name, display_name FROM salts WHERE normalized_name = ?",
                (norm,),
            ).fetchone()
            return dict(row) if row else None

    def upsert_medicine(
        self,
        *,
        brand_name: str,
        source: str,
        generic_name: str | None = None,
        dosage_form: str | None = None,
        external_source: str | None = None,
        external_id: str | None = None,
        source_date: str | None = None,
        salts: list[dict[str, Any]] | None = None,
    ) -> dict[str, Any]:
        """Create or update a medicine (and optionally link salts) in one transaction."""
        clean_brand = re.sub(r"\s+", " ", brand_name.strip())
        if not clean_brand:
            raise ValueError("Medicine brand_name must not be empty.")
        norm_brand = clean_brand.lower()
        now = _utc_now_iso()

        with self._connect() as conn:
            medicine_id: int | None = None
            if external_source and external_id:
                existing = conn.execute(
                    """
                    SELECT medicine_id FROM medicines
                    WHERE external_source = ? AND external_id = ?
                    """,
                    (external_source, external_id),
                ).fetchone()
                if existing is not None:
                    medicine_id = int(existing["medicine_id"])
                    conn.execute(
                        """
                        UPDATE medicines
                        SET brand_name = ?,
                            normalized_brand_name = ?,
                            generic_name = ?,
                            dosage_form = ?,
                            source = ?,
                            source_date = ?,
                            updated_at = ?
                        WHERE medicine_id = ?
                        """,
                        (
                            clean_brand,
                            norm_brand,
                            generic_name,
                            dosage_form,
                            source,
                            source_date,
                            now,
                            medicine_id,
                        ),
                    )

            if medicine_id is None:
                cursor = conn.execute(
                    """
                    INSERT INTO medicines (
                        brand_name, normalized_brand_name, generic_name, dosage_form,
                        external_source, external_id, source, source_date,
                        created_at, updated_at
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        clean_brand,
                        norm_brand,
                        generic_name,
                        dosage_form,
                        external_source,
                        external_id,
                        source,
                        source_date,
                        now,
                        now,
                    ),
                )
                assert cursor.lastrowid is not None
                medicine_id = int(cursor.lastrowid)

            if salts is not None:
                for salt_spec in salts:
                    salt_norm = _normalize_text(str(salt_spec["normalized_name"]))
                    if not salt_norm:
                        raise ValueError("Linked salt normalized_name must not be empty.")
                    salt_disp = str(
                        salt_spec.get("display_name") or salt_spec["normalized_name"]
                    ).strip()
                    conn.execute(
                        """
                        INSERT INTO salts (normalized_name, display_name)
                        VALUES (?, ?)
                        ON CONFLICT(normalized_name) DO NOTHING
                        """,
                        (salt_norm, salt_disp or salt_norm),
                    )
                    salt_row = conn.execute(
                        "SELECT salt_id FROM salts WHERE normalized_name = ?",
                        (salt_norm,),
                    ).fetchone()
                    assert salt_row is not None
                    conn.execute(
                        """
                        INSERT INTO medicine_salts (medicine_id, salt_id, strength_text)
                        VALUES (?, ?, ?)
                        ON CONFLICT(medicine_id, salt_id) DO UPDATE SET
                            strength_text = excluded.strength_text
                        """,
                        (
                            medicine_id,
                            int(salt_row["salt_id"]),
                            salt_spec.get("strength_text"),
                        ),
                    )

        result = self.get_medicine_by_id(medicine_id)
        assert result is not None
        return result

    def link_medicine_salt(
        self,
        *,
        medicine_id: int,
        salt_id: int,
        strength_text: str | None = None,
    ) -> None:
        """Link an existing medicine to an existing salt, enforcing foreign keys."""
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO medicine_salts (medicine_id, salt_id, strength_text)
                VALUES (?, ?, ?)
                ON CONFLICT(medicine_id, salt_id) DO UPDATE SET
                    strength_text = excluded.strength_text
                """,
                (medicine_id, salt_id, strength_text),
            )

    def get_medicine_by_id(self, medicine_id: int) -> dict[str, Any] | None:
        """Fetch a medicine by integer primary key along with its linked salts."""
        with self._connect() as conn:
            med_row = conn.execute(
                "SELECT * FROM medicines WHERE medicine_id = ?",
                (medicine_id,),
            ).fetchone()
            if med_row is None:
                return None

            salt_rows = conn.execute(
                """
                SELECT s.salt_id, s.normalized_name, s.display_name, ms.strength_text
                FROM medicine_salts ms
                JOIN salts s ON s.salt_id = ms.salt_id
                WHERE ms.medicine_id = ?
                ORDER BY s.salt_id ASC
                """,
                (medicine_id,),
            ).fetchall()

            med = dict(med_row)
            med["salts"] = [dict(r) for r in salt_rows]
            return med

    def search_medicines_by_name(
        self,
        query: str,
        *,
        limit: int = 5,
    ) -> list[tuple[dict[str, Any], float]]:
        """Search local catalog medicines by brand or salt name, returning (med, score 0..100)."""
        norm_q = _normalize_text(query)
        if not norm_q:
            return []

        like_pattern = f"%{norm_q}%"
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT DISTINCT m.medicine_id
                FROM medicines m
                LEFT JOIN medicine_salts ms ON ms.medicine_id = m.medicine_id
                LEFT JOIN salts s ON s.salt_id = ms.salt_id
                WHERE m.normalized_brand_name LIKE ?
                   OR s.normalized_name LIKE ?
                LIMIT 50
                """,
                (like_pattern, like_pattern),
            ).fetchall()

        scored: list[tuple[dict[str, Any], float]] = []
        for r in rows:
            med = self.get_medicine_by_id(int(r["medicine_id"]))
            if med is None:
                continue
            brand_score = float(fuzz.WRatio(norm_q, med["normalized_brand_name"]))
            salt_scores = [
                float(fuzz.WRatio(norm_q, s["normalized_name"])) for s in med["salts"]
            ]
            best_score = max([brand_score, *salt_scores])
            scored.append((med, best_score))

        scored.sort(key=lambda item: item[1], reverse=True)
        return scored[:limit]

    def upsert_interaction(
        self,
        *,
        salt_id_1: int,
        salt_id_2: int,
        severity: str,
        description: str,
        source: str,
        source_date: str | None = None,
        dataset_version: str | None = None,
        verification_metadata: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        """Store an unordered salt-pair interaction once using canonical ordering."""
        if salt_id_1 == salt_id_2:
            raise ValueError("Self-interaction pairs are not permitted.")
        salt_a_id, salt_b_id = (
            (salt_id_1, salt_id_2) if salt_id_1 < salt_id_2 else (salt_id_2, salt_id_1)
        )
        metadata_json = json.dumps(verification_metadata or {})

        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO interactions (
                    salt_a_id, salt_b_id, severity, description, source,
                    source_date, dataset_version, verification_metadata_json
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(salt_a_id, salt_b_id) DO UPDATE SET
                    severity = excluded.severity,
                    description = excluded.description,
                    source = excluded.source,
                    source_date = excluded.source_date,
                    dataset_version = excluded.dataset_version,
                    verification_metadata_json = excluded.verification_metadata_json
                """,
                (
                    salt_a_id,
                    salt_b_id,
                    severity,
                    description,
                    source,
                    source_date,
                    dataset_version,
                    metadata_json,
                ),
            )
            row = conn.execute(
                "SELECT * FROM interactions WHERE salt_a_id = ? AND salt_b_id = ?",
                (salt_a_id, salt_b_id),
            ).fetchone()
            assert row is not None
            return self._row_to_interaction(row)

    def get_interaction_by_salt_pair(
        self,
        salt_id_1: int,
        salt_id_2: int,
    ) -> dict[str, Any] | None:
        """Look up an interaction for an unordered salt pair."""
        if salt_id_1 == salt_id_2:
            return None
        salt_a_id, salt_b_id = (
            (salt_id_1, salt_id_2) if salt_id_1 < salt_id_2 else (salt_id_2, salt_id_1)
        )
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM interactions WHERE salt_a_id = ? AND salt_b_id = ?",
                (salt_a_id, salt_b_id),
            ).fetchone()
            return self._row_to_interaction(row) if row else None

    def upsert_dataset_version(
        self,
        *,
        dataset_id: str,
        version: str,
        source: str,
        license_reference: str | None = None,
        retrieval_date: str | None = None,
        import_date: str | None = None,
        record_count: int = 0,
        metadata: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        """Record or update provenance metadata for an imported dataset."""
        clean_id = dataset_id.strip()
        if not clean_id:
            raise ValueError("dataset_id must not be empty.")
        effective_import_date = import_date or _utc_now_iso()
        metadata_json = json.dumps(metadata or {})

        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO dataset_versions (
                    dataset_id, version, source, license_reference,
                    retrieval_date, import_date, record_count, metadata_json
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(dataset_id) DO UPDATE SET
                    version = excluded.version,
                    source = excluded.source,
                    license_reference = excluded.license_reference,
                    retrieval_date = excluded.retrieval_date,
                    import_date = excluded.import_date,
                    record_count = excluded.record_count,
                    metadata_json = excluded.metadata_json
                """,
                (
                    clean_id,
                    version,
                    source,
                    license_reference,
                    retrieval_date,
                    effective_import_date,
                    record_count,
                    metadata_json,
                ),
            )
            row = conn.execute(
                "SELECT * FROM dataset_versions WHERE dataset_id = ?",
                (clean_id,),
            ).fetchone()
            assert row is not None
            return self._row_to_dataset_version(row)

    def get_dataset_version(self, dataset_id: str) -> dict[str, Any] | None:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM dataset_versions WHERE dataset_id = ?",
                (dataset_id.strip(),),
            ).fetchone()
            return self._row_to_dataset_version(row) if row else None

    def list_dataset_versions(self) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM dataset_versions ORDER BY import_date DESC"
            ).fetchall()
            return [self._row_to_dataset_version(r) for r in rows]

    @staticmethod
    def _row_to_interaction(row: sqlite3.Row) -> dict[str, Any]:
        return {
            "interaction_id": row["interaction_id"],
            "salt_a_id": row["salt_a_id"],
            "salt_b_id": row["salt_b_id"],
            "severity": row["severity"],
            "description": row["description"],
            "source": row["source"],
            "source_date": row["source_date"],
            "dataset_version": row["dataset_version"],
            "verification_metadata": json.loads(row["verification_metadata_json"]),
        }

    @staticmethod
    def _row_to_dataset_version(row: sqlite3.Row) -> dict[str, Any]:
        return {
            "dataset_id": row["dataset_id"],
            "version": row["version"],
            "source": row["source"],
            "license_reference": row["license_reference"],
            "retrieval_date": row["retrieval_date"],
            "import_date": row["import_date"],
            "record_count": row["record_count"],
            "metadata": json.loads(row["metadata_json"]),
        }
