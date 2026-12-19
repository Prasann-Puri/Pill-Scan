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
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS salt_aliases (
                    alias_normalized TEXT PRIMARY KEY,
                    salt_id INTEGER NOT NULL,
                    source TEXT NOT NULL,
                    verified_at TEXT NOT NULL,
                    FOREIGN KEY (salt_id) REFERENCES salts (salt_id) ON DELETE CASCADE
                );
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS adverse_effects (
                    effect_id INTEGER PRIMARY KEY AUTOINCREMENT,
                    salt_id INTEGER NOT NULL,
                    reaction_text TEXT NOT NULL,
                    effect_scope TEXT NOT NULL DEFAULT 'individual'
                        CHECK (effect_scope IN ('individual', 'interaction')),
                    related_salt_id INTEGER,
                    source TEXT NOT NULL,
                    source_date TEXT,
                    dataset_version TEXT,
                    attribution_note TEXT,
                    FOREIGN KEY (salt_id) REFERENCES salts (salt_id) ON DELETE CASCADE,
                    FOREIGN KEY (related_salt_id) REFERENCES salts (salt_id) ON DELETE CASCADE
                );
                """
            )
            conn.execute(
                """
                CREATE UNIQUE INDEX IF NOT EXISTS idx_adverse_effects_unique
                ON adverse_effects (salt_id, reaction_text, effect_scope, COALESCE(related_salt_id, 0), source);
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS timing_guidance (
                    guidance_id INTEGER PRIMARY KEY AUTOINCREMENT,
                    salt_a_id INTEGER NOT NULL,
                    salt_b_id INTEGER,
                    separation_minutes INTEGER,
                    food_instruction TEXT,
                    explanation TEXT NOT NULL,
                    resolves_interaction INTEGER NOT NULL DEFAULT 0
                        CHECK (resolves_interaction IN (0, 1)),
                    interaction_mechanism TEXT NOT NULL DEFAULT 'unknown'
                        CHECK (interaction_mechanism IN ('absorption', 'systemic', 'unknown')),
                    source TEXT NOT NULL,
                    source_date TEXT,
                    dataset_version TEXT,
                    CHECK (salt_b_id IS NULL OR salt_a_id < salt_b_id),
                    FOREIGN KEY (salt_a_id) REFERENCES salts (salt_id) ON DELETE CASCADE,
                    FOREIGN KEY (salt_b_id) REFERENCES salts (salt_id) ON DELETE CASCADE
                );
                """
            )
            conn.execute(
                """
                CREATE UNIQUE INDEX IF NOT EXISTS idx_timing_guidance_unique
                ON timing_guidance (salt_a_id, COALESCE(salt_b_id, 0), COALESCE(food_instruction, ''), source);
                """
            )
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS ddi_covered_salts (
                    salt_id INTEGER NOT NULL,
                    dataset_id TEXT NOT NULL,
                    source TEXT NOT NULL,
                    verified_at TEXT NOT NULL,
                    PRIMARY KEY (salt_id, dataset_id),
                    FOREIGN KEY (salt_id) REFERENCES salts (salt_id) ON DELETE CASCADE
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

    def upsert_salt_alias(
        self,
        *,
        alias_name: str,
        canonical_salt_id: int,
        source: str,
    ) -> dict[str, Any]:
        """Register a verified alias (e.g., acetaminophen -> paracetamol)."""
        alias_norm = _normalize_text(alias_name)
        if not alias_norm:
            raise ValueError("alias_name must not be empty.")
        now = _utc_now_iso()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO salt_aliases (alias_normalized, salt_id, source, verified_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(alias_normalized) DO UPDATE SET
                    salt_id = excluded.salt_id,
                    source = excluded.source,
                    verified_at = excluded.verified_at
                """,
                (alias_norm, canonical_salt_id, source, now),
            )
            row = conn.execute(
                "SELECT * FROM salt_aliases WHERE alias_normalized = ?",
                (alias_norm,),
            ).fetchone()
            assert row is not None
            return dict(row)

    def resolve_salt_by_name_or_alias(self, name: str) -> dict[str, Any] | None:
        """Exact normalized lookup via verified `salt_aliases` or `salts` (no fuzzy guessing)."""
        norm = _normalize_text(name)
        if not norm:
            return None
        with self._connect() as conn:
            alias_row = conn.execute(
                """
                SELECT s.salt_id, s.normalized_name, s.display_name
                FROM salt_aliases a
                JOIN salts s ON s.salt_id = a.salt_id
                WHERE a.alias_normalized = ?
                """,
                (norm,),
            ).fetchone()
            if alias_row is not None:
                return dict(alias_row)
            row = conn.execute(
                "SELECT salt_id, normalized_name, display_name FROM salts WHERE normalized_name = ?",
                (norm,),
            ).fetchone()
            return dict(row) if row else None

    def upsert_adverse_effect(
        self,
        *,
        salt_id: int,
        reaction_text: str,
        source: str,
        effect_scope: str = "individual",
        related_salt_id: int | None = None,
        source_date: str | None = None,
        dataset_version: str | None = None,
        attribution_note: str | None = None,
    ) -> dict[str, Any]:
        """Store a verified adverse effect for an individual salt or salt pair."""
        clean_text = re.sub(r"\s+", " ", reaction_text.strip())
        if not clean_text:
            raise ValueError("reaction_text must not be empty.")
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO adverse_effects (
                    salt_id, reaction_text, effect_scope, related_salt_id,
                    source, source_date, dataset_version, attribution_note
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT DO NOTHING
                """,
                (
                    salt_id,
                    clean_text,
                    effect_scope,
                    related_salt_id,
                    source,
                    source_date,
                    dataset_version,
                    attribution_note,
                ),
            )
            row = conn.execute(
                """
                SELECT * FROM adverse_effects
                WHERE salt_id = ? AND reaction_text = ? AND effect_scope = ?
                  AND COALESCE(related_salt_id, 0) = ? AND source = ?
                """,
                (salt_id, clean_text, effect_scope, related_salt_id or 0, source),
            ).fetchone()
            assert row is not None
            return dict(row)

    def get_adverse_effects_for_salt(self, salt_id: int) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT * FROM adverse_effects
                WHERE salt_id = ?
                ORDER BY effect_scope ASC, effect_id ASC
                """,
                (salt_id,),
            ).fetchall()
            return [dict(r) for r in rows]

    def upsert_timing_guidance(
        self,
        *,
        salt_a_id: int,
        salt_b_id: int | None = None,
        separation_minutes: int | None = None,
        food_instruction: str | None = None,
        explanation: str,
        resolves_interaction: bool = False,
        interaction_mechanism: str = "unknown",
        source: str,
        source_date: str | None = None,
        dataset_version: str | None = None,
    ) -> dict[str, Any]:
        """Store verified timing or food guidance (unordered when pair, never invented)."""
        a_id, b_id = (salt_a_id, None)
        if salt_b_id is not None:
            if salt_a_id == salt_b_id:
                raise ValueError("Self-pair timing guidance is not permitted.")
            a_id, b_id = (salt_a_id, salt_b_id) if salt_a_id < salt_b_id else (salt_b_id, salt_a_id)

        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO timing_guidance (
                    salt_a_id, salt_b_id, separation_minutes, food_instruction,
                    explanation, resolves_interaction, interaction_mechanism,
                    source, source_date, dataset_version
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT DO UPDATE SET
                    separation_minutes = excluded.separation_minutes,
                    explanation = excluded.explanation,
                    resolves_interaction = excluded.resolves_interaction,
                    interaction_mechanism = excluded.interaction_mechanism,
                    source_date = excluded.source_date,
                    dataset_version = excluded.dataset_version
                """,
                (
                    a_id,
                    b_id,
                    separation_minutes,
                    food_instruction,
                    explanation.strip(),
                    1 if resolves_interaction else 0,
                    interaction_mechanism,
                    source,
                    source_date,
                    dataset_version,
                ),
            )
            row = conn.execute(
                """
                SELECT * FROM timing_guidance
                WHERE salt_a_id = ? AND COALESCE(salt_b_id, 0) = ?
                  AND COALESCE(food_instruction, '') = ? AND source = ?
                """,
                (a_id, b_id or 0, food_instruction or "", source),
            ).fetchone()
            assert row is not None
            return dict(row)

    def get_timing_guidance_for_salts(self, salt_ids: list[int]) -> list[dict[str, Any]]:
        """Return single-salt food/timing rules and pairwise separation guidance for [salt_ids]."""
        if not salt_ids:
            return []
        unique_ids = sorted(set(salt_ids))
        placeholders = ",".join("?" for _ in unique_ids)
        with self._connect() as conn:
            rows = conn.execute(
                f"""
                SELECT * FROM timing_guidance
                WHERE (salt_a_id IN ({placeholders}) AND salt_b_id IS NULL)
                   OR (salt_a_id IN ({placeholders}) AND salt_b_id IN ({placeholders}))
                ORDER BY guidance_id ASC
                """,
                (*unique_ids, *unique_ids, *unique_ids),
            ).fetchall()
            return [dict(r) for r in rows]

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
            conn.execute(
                """
                INSERT INTO ddi_covered_salts (salt_id, dataset_id, source, verified_at)
                VALUES (?, ?, ?, ?), (?, ?, ?, ?)
                ON CONFLICT(salt_id, dataset_id) DO UPDATE SET
                    source = excluded.source,
                    verified_at = excluded.verified_at
                """,
                (
                    salt_a_id,
                    "ddinter" if source.strip().lower() == "ddinter" else source.strip().lower().replace(" ", "_"),
                    source,
                    _utc_now_iso(),
                    salt_b_id,
                    "ddinter" if source.strip().lower() == "ddinter" else source.strip().lower().replace(" ", "_"),
                    source,
                    _utc_now_iso(),
                ),
            )
            row = conn.execute(
                "SELECT * FROM interactions WHERE salt_a_id = ? AND salt_b_id = ?",
                (salt_a_id, salt_b_id),
            ).fetchone()
            assert row is not None
            return self._row_to_interaction(row)

    def import_ddi_batch_atomic(
        self,
        *,
        interactions: list[dict[str, Any]],
        dataset_id: str,
        version: str,
        source: str,
        license_reference: str,
        retrieval_date: str | None,
        metadata: dict[str, Any],
    ) -> dict[str, Any]:
        """Atomically persist all DDI interactions, covered salts, and dataset version."""
        now = _utc_now_iso()
        clean_id = dataset_id.strip()
        if not clean_id:
            raise ValueError("dataset_id must not be empty.")
        metadata_json = json.dumps(metadata)

        with self._connect() as conn:
            for item in interactions:
                s1 = int(item["salt_id_1"])
                s2 = int(item["salt_id_2"])
                if s1 == s2:
                    raise ValueError("Self-interaction pairs are not permitted.")
                salt_a_id, salt_b_id = (s1, s2) if s1 < s2 else (s2, s1)
                ver_meta = json.dumps(item.get("verification_metadata") or {})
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
                        item["severity"],
                        item["description"],
                        source,
                        retrieval_date,
                        version,
                        ver_meta,
                    ),
                )
                conn.execute(
                    """
                    INSERT INTO ddi_covered_salts (salt_id, dataset_id, source, verified_at)
                    VALUES (?, ?, ?, ?), (?, ?, ?, ?)
                    ON CONFLICT(salt_id, dataset_id) DO UPDATE SET
                        source = excluded.source,
                        verified_at = excluded.verified_at
                    """,
                    (salt_a_id, clean_id, source, now, salt_b_id, clean_id, source, now),
                )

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
                    now,
                    len(interactions),
                    metadata_json,
                ),
            )
            row = conn.execute(
                "SELECT * FROM dataset_versions WHERE dataset_id = ?",
                (clean_id,),
            ).fetchone()
            assert row is not None
            return self._row_to_dataset_version(row)

    def mark_salt_ddi_covered(
        self,
        *,
        salt_id: int,
        dataset_id: str = "ddinter",
        source: str = "DDInter",
    ) -> None:
        """Record that [salt_id] is demonstrably covered by an imported DDI dataset."""
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO ddi_covered_salts (salt_id, dataset_id, source, verified_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(salt_id, dataset_id) DO UPDATE SET
                    source = excluded.source,
                    verified_at = excluded.verified_at
                """,
                (salt_id, dataset_id.strip(), source.strip(), _utc_now_iso()),
            )

    def get_ddi_covered_salt_ids(self, dataset_id: str | None = None) -> set[int]:
        """Return all salt_ids demonstrably covered by imported DDI datasets."""
        with self._connect() as conn:
            if dataset_id is not None:
                rows = conn.execute(
                    "SELECT DISTINCT salt_id FROM ddi_covered_salts WHERE dataset_id = ?",
                    (dataset_id.strip(),),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT DISTINCT salt_id FROM ddi_covered_salts"
                ).fetchall()
            return {int(r["salt_id"]) for r in rows}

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
