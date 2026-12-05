"""Interaction and duplicate-ingredient checking service aligned with Flutter CheckResult."""

from __future__ import annotations

import re
from collections import defaultdict
from itertools import combinations
from typing import Any

from app.clients.cdci import NRCeSCDCIClient
from app.clients.interactions import InteractionProvider
from app.clients.openfda import OpenFDAClient
from app.clients.rxnorm import RxNormClient
from app.core.cache import SQLiteCache
from app.core.catalog_repository import CatalogRepository
from app.core.safety import MEDICAL_DISCLAIMER

_SALT_SUFFIXES = (
    "hydrochloride",
    "hcl",
    "sodium",
    "potassium",
    "maleate",
    "tartrate",
    "sulfate",
    "sulphate",
    "phosphate",
    "citrate",
    "acetate",
    "fumarate",
    "mesylate",
    "besylate",
    "monohydrate",
    "dihydrate",
)


def _normalize_ingredient_name(name: str) -> str:
    cleaned = re.sub(r"\s+", " ", name.lower()).strip()
    for suffix in _SALT_SUFFIXES:
        cleaned = re.sub(rf"\b{suffix}\b", "", cleaned).strip()
    return re.sub(r"\s+", " ", cleaned).strip()


def _normalize_severity(raw: str | None) -> str:
    val = (raw or "").strip().lower()
    if val in {"major", "severe", "high", "contraindicated"}:
        return "major"
    if val in {"minor", "mild", "low"}:
        return "minor"
    return "moderate"


class InteractionCheckerService:
    """Stateless, deterministic duplicate and interaction checker backed by CatalogRepository."""

    def __init__(
        self,
        *,
        rxnorm: RxNormClient,
        openfda: OpenFDAClient,
        cdci: NRCeSCDCIClient,
        interaction_provider: InteractionProvider,
        cache: SQLiteCache,
        catalog: CatalogRepository,
    ) -> None:
        self.rxnorm = rxnorm
        self.openfda = openfda
        self.cdci = cdci
        self.interaction_provider = interaction_provider
        self.cache = cache
        self.catalog = catalog

    async def check(self, *, medicine_ids: list[int]) -> dict[str, Any]:
        """Run duplicate and pairwise interaction checks for integer medicine_ids."""
        unique_ids = list(dict.fromkeys(medicine_ids))
        unchecked_by_id: dict[int, str] = {}
        resolved_meds: list[dict[str, Any]] = []

        for mid in unique_ids:
            med = self.catalog.get_medicine_by_id(mid)
            if med is None:
                unchecked_by_id[mid] = "Medicine not found in catalog"
                continue
            if not med.get("salts"):
                unchecked_by_id[mid] = "Active ingredient not found"
                continue
            resolved_meds.append(med)

        # 1. Duplicate active-ingredient detection across distinct medicines
        salt_to_med_ids: dict[str, list[int]] = defaultdict(list)
        for med in resolved_meds:
            mid = int(med["medicine_id"])
            seen_salts: set[str] = set()
            for salt in med["salts"]:
                norm = _normalize_ingredient_name(str(salt["normalized_name"]))
                if norm and norm not in seen_salts:
                    seen_salts.add(norm)
                    salt_to_med_ids[norm].append(mid)

        duplicates: list[dict[str, Any]] = []
        for salt_name, med_ids in salt_to_med_ids.items():
            if len(med_ids) >= 2:
                duplicates.append(
                    {
                        "salt": salt_name,
                        "medicine_ids": med_ids,
                        "severity": "moderate",
                        "message": (
                            f"More than one of your medicines contains {salt_name}. "
                            "Please ask your doctor."
                        ),
                    }
                )

        # 2. Pairwise interaction checks across DIFFERENT medicines (skip intra-medicine combos)
        provider_available = bool(self.interaction_provider.status().get("available"))
        ddi_dataset_present = self._has_local_ddi_coverage()
        has_any_ddi_source = provider_available or ddi_dataset_present

        interactions: list[dict[str, Any]] = []
        seen_pair_keys: set[tuple[str, str, tuple[int, ...]]] = set()

        if not has_any_ddi_source and len(resolved_meds) >= 2:
            for med in resolved_meds:
                mid = int(med["medicine_id"])
                unchecked_by_id.setdefault(mid, "No verified interaction dataset configured")
        elif has_any_ddi_source and len(resolved_meds) >= 2:
            for med_a, med_b in combinations(resolved_meds, 2):
                mid_a = int(med_a["medicine_id"])
                mid_b = int(med_b["medicine_id"])
                for salt_a in med_a["salts"]:
                    for salt_b in med_b["salts"]:
                        id_a = int(salt_a["salt_id"])
                        id_b = int(salt_b["salt_id"])
                        if id_a == id_b:
                            continue

                        record = None
                        if ddi_dataset_present:
                            record = self.catalog.get_interaction_by_salt_pair(id_a, id_b)
                        if record is None and provider_available:
                            provider_payload = await self.interaction_provider.check_pair(
                                ingredient_a=str(salt_a["normalized_name"]),
                                ingredient_b=str(salt_b["normalized_name"]),
                            )
                            if provider_payload is None:
                                unchecked_by_id.setdefault(
                                    mid_a, "Pair could not be verified in interaction source"
                                )
                                unchecked_by_id.setdefault(
                                    mid_b, "Pair could not be verified in interaction source"
                                )
                                continue
                            items = provider_payload.get("interactions") or []
                            if items:
                                first = items[0]
                                record = {
                                    "severity": first.get("severity"),
                                    "description": first.get("description")
                                    or "Interaction reported by verified source.",
                                    "source": self.interaction_provider.status().get("source_name")
                                    or "DrugBank",
                                    "source_date": None,
                                }

                        if record is None:
                            continue

                        name_a = str(salt_a["normalized_name"])
                        name_b = str(salt_b["normalized_name"])
                        pair_names = (name_a, name_b) if name_a <= name_b else (name_b, name_a)
                        med_pair = tuple(sorted((mid_a, mid_b)))
                        dedup_key = (pair_names[0], pair_names[1], med_pair)
                        if dedup_key in seen_pair_keys:
                            continue
                        seen_pair_keys.add(dedup_key)

                        interactions.append(
                            {
                                "salt_a": pair_names[0],
                                "salt_b": pair_names[1],
                                "medicine_ids": list(med_pair),
                                "severity": _normalize_severity(record.get("severity")),
                                "description": str(record["description"]),
                                "source": str(record["source"]),
                                "source_date": record.get("source_date"),
                            }
                        )

        unchecked = [
            {"medicine_id": mid, "reason": reason}
            for mid, reason in unchecked_by_id.items()
        ]

        # 3. Four-state overall status & plain-language summary (never says "safe")
        if any(item["severity"] == "major" for item in interactions):
            overall = "red"
            summary = (
                "Two of your medicines should not be taken together without "
                "asking your doctor."
            )
        elif duplicates or interactions:
            overall = "yellow"
            summary = (
                "Two of your medicines share the same ingredient. Please ask your doctor."
                if duplicates
                else "A potential interaction was found between your medicines. Please ask your doctor."
            )
        elif unchecked or (resolved_meds and not has_any_ddi_source):
            overall = "grey"
            summary = (
                "One or more medicines could not be checked. "
                "Please ask your doctor or pharmacist."
            )
        else:
            overall = "green"
            summary = (
                "No known problem found with your medicines. "
                "Please confirm with your doctor or pharmacist."
            )

        return {
            "overall": overall,
            "summary": summary,
            "duplicates": duplicates,
            "interactions": interactions,
            "unchecked": unchecked,
            "data_version": self._resolve_data_version(),
            "disclaimer": MEDICAL_DISCLAIMER,
        }

    def _has_local_ddi_coverage(self) -> bool:
        versions = self.catalog.list_dataset_versions()
        return any(
            (v.get("metadata") or {}).get("kind") == "ddi" or v.get("dataset_id") == "ddinter"
            for v in versions
        )

    def _resolve_data_version(self) -> str:
        versions = self.catalog.list_dataset_versions()
        if not versions:
            return "catalog-unseeded"
        latest = versions[0]
        return str(latest.get("retrieval_date") or latest.get("version") or "catalog-unseeded")
