"""Read-only PostgreSQL catalog repository backed by V5 production-approved API views."""

from __future__ import annotations

import re
from contextlib import contextmanager
from typing import Any, Iterator

import psycopg2
import psycopg2.extras
from rapidfuzz import fuzz


def _normalize_text(value: str) -> str:
    return re.sub(r"\s+", " ", value.strip().lower())


class PostgresCatalogRepository:
    """Least-privilege PostgreSQL repository querying only V5 core.v_* API views."""

    is_read_only: bool = True

    def __init__(
        self,
        database_url: str,
        *,
        api_role: str = "pillsafe_api_prod",
    ) -> None:
        self.database_url = database_url
        self.api_role = api_role.strip()

    @contextmanager
    def _connect(self) -> Iterator[psycopg2.extensions.cursor]:
        try:
            conn = psycopg2.connect(self.database_url)
        except psycopg2.Error as exc:
            raise ConnectionError("PostgreSQL catalog unavailable.") from exc
        try:
            with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
                if self.api_role:
                    if not re.fullmatch(r"[a-z_][a-z0-9_]*", self.api_role):
                        raise ValueError(f"Invalid PostgreSQL role identifier: {self.api_role}")
                    cur.execute(f"SET LOCAL ROLE {self.api_role};")
                yield cur
            conn.commit()
        except psycopg2.Error as exc:
            conn.rollback()
            raise ConnectionError("PostgreSQL catalog unavailable.") from exc
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    def get_medicine_by_id(self, medicine_id: int) -> dict[str, Any] | None:
        """Fetch a verified medicine product and its verified active ingredients."""
        with self._connect() as cur:
            cur.execute(
                """
                SELECT m.*, ds.display_name AS source
                FROM core.v_api_medicine_products m
                LEFT JOIN core.v_api_dataset_sources ds ON ds.source_id = m.source_id
                WHERE m.medicine_id = %s
                """,
                (medicine_id,),
            )
            med_row = cur.fetchone()
            if med_row is None:
                return None

            cur.execute(
                """
                SELECT
                    i.ingredient_id AS salt_id,
                    i.normalized_name,
                    i.display_name,
                    pi.strength_text
                FROM core.v_api_product_ingredients pi
                JOIN core.v_api_ingredients i ON i.ingredient_id = pi.ingredient_id
                WHERE pi.medicine_id = %s
                ORDER BY pi.ingredient_order ASC, i.ingredient_id ASC
                """,
                (medicine_id,),
            )
            salt_rows = cur.fetchall()
            med = dict(med_row)
            med["salts"] = [dict(r) for r in salt_rows]
            return med

    def search_medicines_by_name(
        self,
        query: str,
        *,
        limit: int = 5,
    ) -> list[tuple[dict[str, Any], float]]:
        """Search verified medicine products by brand or active ingredient name."""
        norm_q = re.sub(r"\s+", " ", re.sub(r"[-_/]+", " ", _normalize_text(query))).strip()
        # Fix common OCR digit lookalikes inside numeric strength tokens (e.g. 6S0 -> 650, 65O -> 650)
        fixed_tokens = []
        for tok in norm_q.split(" "):
            if any(ch.isdigit() for ch in tok):
                tok = re.sub(r"[oO]", "0", tok)
                tok = re.sub(r"[sS]", "5", tok)
                tok = re.sub(r"[lI]", "1", tok)
            fixed_tokens.append(tok)
        norm_q = " ".join(fixed_tokens)
        if not norm_q:
            return []

        like_pattern = f"%{norm_q}%"
        prefix_pattern = f"{norm_q}%"
        with self._connect() as cur:
            cur.execute(
                """
                SELECT m.medicine_id
                FROM core.v_api_medicine_products m
                LEFT JOIN core.v_api_product_ingredients pi ON pi.medicine_id = m.medicine_id
                LEFT JOIN core.v_api_ingredients i ON i.ingredient_id = pi.ingredient_id
                WHERE m.normalized_brand_name LIKE %s
                   OR i.normalized_name LIKE %s
                GROUP BY m.medicine_id, m.normalized_brand_name
                ORDER BY
                    (m.normalized_brand_name = %s) DESC,
                    (m.normalized_brand_name LIKE %s) DESC,
                    GREATEST(
                        similarity(m.normalized_brand_name, %s),
                        COALESCE(MAX(similarity(i.normalized_name, %s)), 0)
                    ) DESC,
                    length(m.normalized_brand_name) ASC,
                    m.medicine_id ASC
                LIMIT 50
                """,
                (like_pattern, like_pattern, norm_q, prefix_pattern, norm_q, norm_q),
            )
            ids = [int(r["medicine_id"]) for r in cur.fetchall()]

        scored: list[tuple[dict[str, Any], float]] = []
        for mid in ids:
            med = self.get_medicine_by_id(mid)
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

    def resolve_salt_by_name_or_alias(self, name: str) -> dict[str, Any] | None:
        """Exact normalized lookup via verified aliases or verified ingredients."""
        norm = _normalize_text(name)
        if not norm:
            return None
        with self._connect() as cur:
            cur.execute(
                """
                SELECT i.ingredient_id AS salt_id, i.normalized_name, i.display_name
                FROM core.v_api_ingredient_aliases a
                JOIN core.v_api_ingredients i ON i.ingredient_id = a.ingredient_id
                WHERE a.alias_normalized = %s
                LIMIT 1
                """,
                (norm,),
            )
            alias_row = cur.fetchone()
            if alias_row is not None:
                return dict(alias_row)

            cur.execute(
                """
                SELECT ingredient_id AS salt_id, normalized_name, display_name
                FROM core.v_api_ingredients
                WHERE normalized_name = %s
                LIMIT 1
                """,
                (norm,),
            )
            row = cur.fetchone()
            return dict(row) if row else None

    def get_interaction_by_salt_pair(
        self,
        salt_id_1: int,
        salt_id_2: int,
    ) -> dict[str, Any] | None:
        """Look up a verified production interaction for an unordered ingredient pair."""
        if salt_id_1 == salt_id_2:
            return None
        a_id, b_id = (salt_id_1, salt_id_2) if salt_id_1 < salt_id_2 else (salt_id_2, salt_id_1)
        with self._connect() as cur:
            cur.execute(
                """
                SELECT
                    v.interaction_id,
                    v.ingredient_a_id AS salt_a_id,
                    v.ingredient_b_id AS salt_b_id,
                    v.severity,
                    v.description,
                    ds.display_name AS source,
                    NULL::text AS source_date
                FROM core.v_verified_production_interactions v
                JOIN core.v_api_dataset_sources ds ON ds.source_id = v.source_id
                WHERE v.ingredient_a_id = %s AND v.ingredient_b_id = %s
                LIMIT 1
                """,
                (a_id, b_id),
            )
            row = cur.fetchone()
            return dict(row) if row else None

    def get_ddi_covered_salt_ids(self, dataset_id: str | None = None) -> set[int]:
        """Return ingredient IDs with an active, verified authoritative coverage baseline."""
        with self._connect() as cur:
            cur.execute(
                """
                SELECT DISTINCT ingredient_id
                FROM core.v_api_evidence_coverage
                WHERE coverage_scope = 'ingredient'
                  AND is_active_baseline = TRUE
                  AND authoritative_universe_verified = TRUE
                  AND coverage_status = 'covered'
                  AND ingredient_id IS NOT NULL
                """
            )
            return {int(r["ingredient_id"]) for r in cur.fetchall()}

    def get_adverse_effects_for_salt(self, salt_id: int) -> list[dict[str, Any]]:
        """Return verified adverse effects for a verified ingredient."""
        with self._connect() as cur:
            cur.execute(
                """
                SELECT
                    ae.effect_id,
                    ae.ingredient_id AS salt_id,
                    ae.reaction_text,
                    ae.effect_scope,
                    ae.related_ingredient_id AS related_salt_id,
                    ds.display_name AS source,
                    ae.source_date,
                    ae.dataset_version,
                    ae.attribution_note
                FROM core.v_api_adverse_effects ae
                JOIN core.v_api_dataset_sources ds ON ds.source_id = ae.source_id
                WHERE ae.ingredient_id = %s
                ORDER BY ae.effect_scope ASC, ae.effect_id ASC
                """,
                (salt_id,),
            )
            return [dict(r) for r in cur.fetchall()]

    def get_timing_guidance_for_salts(self, salt_ids: list[int]) -> list[dict[str, Any]]:
        """Return verified single-ingredient or pairwise timing guidance."""
        if not salt_ids:
            return []
        unique_ids = sorted(set(salt_ids))
        with self._connect() as cur:
            cur.execute(
                """
                SELECT
                    tg.guidance_id,
                    tg.ingredient_a_id AS salt_a_id,
                    tg.ingredient_b_id AS salt_b_id,
                    tg.separation_minutes,
                    tg.food_instruction,
                    tg.explanation,
                    tg.resolves_interaction,
                    tg.interaction_mechanism,
                    ds.display_name AS source,
                    tg.source_date,
                    tg.dataset_version
                FROM core.v_api_timing_guidance tg
                JOIN core.v_api_dataset_sources ds ON ds.source_id = tg.source_id
                WHERE (tg.ingredient_a_id = ANY(%s) AND tg.ingredient_b_id IS NULL)
                   OR (tg.ingredient_a_id = ANY(%s) AND tg.ingredient_b_id = ANY(%s))
                ORDER BY tg.guidance_id ASC
                """,
                (unique_ids, unique_ids, unique_ids),
            )
            return [dict(r) for r in cur.fetchall()]

    def list_dataset_versions(self) -> list[dict[str, Any]]:
        """Return production-approved dataset versions with completeness metadata."""
        with self._connect() as cur:
            cur.execute(
                """
                SELECT
                    dataset_id,
                    version,
                    source,
                    license_reference,
                    retrieval_date,
                    import_date,
                    record_count,
                    completeness_status
                FROM core.v_dataset_versions
                ORDER BY import_date DESC
                """
            )
            results: list[dict[str, Any]] = []
            for r in cur.fetchall():
                item = dict(r)
                is_ddi = str(item["dataset_id"]).startswith("ONC_HP_DDI:")
                item["metadata"] = {
                    "kind": "ddi" if is_ddi else "catalog",
                    "complete": bool(item.get("completeness_status") == "complete"),
                }
                results.append(item)
            return results

    def health_status(self) -> dict[str, Any]:
        """Return credential-free PostgreSQL connectivity and verified-view status."""
        try:
            with self._connect() as cur:
                cur.execute("SELECT count(*) AS cnt FROM core.v_api_medicine_products;")
                row = cur.fetchone()
                verified_count = int(row["cnt"]) if row else 0
            return {
                "backend": "postgresql",
                "configured": True,
                "available": True,
                "role": self.api_role or "default",
                "verified_products": verified_count,
                "message": "PostgreSQL catalog reachable.",
            }
        except Exception:
            return {
                "backend": "postgresql",
                "configured": True,
                "available": False,
                "role": self.api_role or "default",
                "message": "PostgreSQL catalog unavailable.",
            }

    def upsert_medicine(self, **kwargs: Any) -> dict[str, Any]:
        raise PermissionError("PostgresCatalogRepository is read-only under pillsafe_api_prod.")
