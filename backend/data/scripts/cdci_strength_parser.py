"""Deterministic, read-only CDCI GenericMaster ingredient-strength parser.

Parses ``GenericMaster.Generic Name`` using explicit ingredient-name matching
against ``SubstanceMaster`` entries (including explicit ``(as ...)`` salt/base
expressions). Never infers strength from brand names or positional order, and
returns ``None`` (unverified) for any ambiguous, repeated, or unsupported case.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Literal, Sequence

MappingStatus = Literal["source_matched", "ambiguous", "unsupported", "missing"]

_UNIT_NUM = (
    r"(?:million\s+units?|billion\s+units?|million\s+IU|billion\s+IU|"
    r"mg|mcg|micrograms?|nanograms?|microliters?|kg|g|mL|ml|L|l|"
    r"%|mIU|IU|units?|mEq|mmol|MBq|kBq|mCi|million|billion)"
)
_UNIT_DENOM = (
    r"(?:\d*(?:\.\d+)?\s*(?:mL|ml|L|l|g|mg|mcg|each|vial|actuation|drop|puff|"
    r"sachet|ampoules?|ampules?|syringes?|tablet|capsule|dose|hours?|hr|h|day|patch|cm2|sq\s*cm|m2))"
)
_STRENGTH_RE = re.compile(
    rf"(?P<strength>\b\d+(?:\.\d+)?\s*{_UNIT_NUM}(?:\s*/\s*{_UNIT_DENOM})?)",
    re.IGNORECASE,
)
_AS_PAREN_RE = re.compile(r"\s*\(\s*as\s+(?P<as_name>[^)]+?)\s*\)\s*$", re.IGNORECASE)
_CLAUSE_SPLIT_RE = re.compile(r"\s+and\s+", re.IGNORECASE)


@dataclass(frozen=True, slots=True)
class SubstanceInput:
    """Expected ingredient from CDCI SubstanceMaster."""

    substance_id: str
    substance_name: str


@dataclass(frozen=True, slots=True)
class ParsedClause:
    """One ingredient clause extracted from GenericMaster.Generic Name."""

    clause_order: int
    raw_clause: str
    lead_name: str
    parenthetical_as: str | None
    strength_text: str | None
    denominator_truncated: bool = False


@dataclass(frozen=True, slots=True)
class IngredientStrengthResult:
    """Deterministic strength mapping result for one expected substance."""

    substance_id: str
    substance_name: str
    strength_text: str | None
    status: MappingStatus
    match_type: str | None
    generic_clause_order: int | None
    reason: str | None = None


@dataclass(frozen=True, slots=True)
class ProductStrengthParseResult:
    """Complete strength parse result for one CDCI GenericMaster/product record."""

    generic_name: str
    clauses: list[ParsedClause] = field(default_factory=list)
    ingredients: list[IngredientStrengthResult] = field(default_factory=list)
    is_dual_release: bool = False
    has_repeated_ingredient: bool = False
    overall_status: MappingStatus = "missing"


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip().casefold()


def _extract_clauses(generic_name: str) -> list[ParsedClause]:
    """Split Generic Name into ingredient clauses without breaking dosage-form tails."""
    text = re.sub(r"\s+", " ", generic_name or "").strip()
    if not text:
        return []

    raw_parts = _CLAUSE_SPLIT_RE.split(text)
    merged_parts: list[str] = []
    for part in raw_parts:
        part = part.strip()
        if not part:
            continue
        # Only start a new ingredient clause if this part contains a strength or
        # follows a part that has a strength; otherwise it is a release-form tail
        # such as "conventional release and prolonged-release oral tablet".
        if merged_parts and not _STRENGTH_RE.search(part):
            merged_parts[-1] = f"{merged_parts[-1]} and {part}"
        else:
            merged_parts.append(part)

    clauses: list[ParsedClause] = []
    for idx, raw_clause in enumerate(merged_parts, start=1):
        m = _STRENGTH_RE.search(raw_clause)
        if not m:
            clauses.append(
                ParsedClause(
                    clause_order=idx,
                    raw_clause=raw_clause,
                    lead_name=raw_clause,
                    parenthetical_as=None,
                    strength_text=None,
                )
            )
            continue

        strength_text = re.sub(r"\s+", " ", m.group("strength")).strip()
        # Normalize spacing around '/' only if whitespace was matched
        strength_text = re.sub(r"\s*/\s*", "/", strength_text)
        prefix = raw_clause[: m.start()].strip()
        trailing = raw_clause[m.end() :].lstrip()
        denominator_truncated = trailing.startswith("/")
        if denominator_truncated:
            strength_text = None

        as_name: str | None = None
        as_match = _AS_PAREN_RE.search(prefix)
        if as_match:
            as_name = re.sub(r"\s+", " ", as_match.group("as_name")).strip()
            prefix = prefix[: as_match.start()].strip()

        clauses.append(
            ParsedClause(
                clause_order=idx,
                raw_clause=raw_clause,
                lead_name=prefix,
                parenthetical_as=as_name,
                strength_text=strength_text,
                denominator_truncated=denominator_truncated,
            )
        )
    return clauses


def parse_generic_strengths(
    generic_name: str,
    substances: Sequence[SubstanceInput | tuple[str, str]],
) -> ProductStrengthParseResult:
    """Parse per-ingredient strengths from GenericMaster.Generic Name.

    Args:
        generic_name: Full ``GenericMaster.Generic Name`` string.
        substances: Expected ``SubstanceMaster`` entries for the product.

    Returns:
        ``ProductStrengthParseResult`` with per-ingredient ``strength_text``
        set only when unambiguously verified, or ``None`` otherwise.
    """
    norm_subs = [
        s if isinstance(s, SubstanceInput) else SubstanceInput(str(s[0]), str(s[1]))
        for s in substances
    ]
    clauses = _extract_clauses(generic_name)
    lower_gname = _norm(generic_name)
    is_dual_release = (
        "conventional release and prolonged-release" in lower_gname
        or "immediate release and prolonged-release" in lower_gname
    )

    # Detect repeated substances in SubstanceMaster list
    sub_name_counts: dict[str, int] = {}
    for s in norm_subs:
        key = _norm(s.substance_name)
        sub_name_counts[key] = sub_name_counts.get(key, 0) + 1
    has_repeated_substance = any(c > 1 for c in sub_name_counts.values())

    # Detect repeated lead/as names in clauses
    clause_name_counts: dict[str, int] = {}
    for c in clauses:
        if c.lead_name:
            k = _norm(c.lead_name)
            clause_name_counts[k] = clause_name_counts.get(k, 0) + 1
        if c.parenthetical_as:
            k2 = _norm(c.parenthetical_as)
            clause_name_counts[k2] = clause_name_counts.get(k2, 0) + 1
    has_repeated_clause = any(cnt > 1 for cnt in clause_name_counts.values())
    has_repeated = has_repeated_substance or has_repeated_clause

    # Build candidate matches: substance index -> list of (clause, match_type)
    sub_candidates: dict[int, list[tuple[ParsedClause, str]]] = {
        idx: [] for idx in range(len(norm_subs))
    }
    clause_matched_subs: dict[int, list[int]] = {
        c.clause_order: [] for c in clauses
    }

    for idx, sub in enumerate(norm_subs):
        sname_norm = _norm(sub.substance_name)
        if not sname_norm:
            continue
        for clause in clauses:
            if _norm(clause.lead_name) == sname_norm:
                sub_candidates[idx].append((clause, "exact"))
                clause_matched_subs[clause.clause_order].append(idx)
            elif clause.parenthetical_as and _norm(clause.parenthetical_as) == sname_norm:
                sub_candidates[idx].append((clause, "parenthetical_as"))
                clause_matched_subs[clause.clause_order].append(idx)

    results: list[IngredientStrengthResult] = []
    for idx, sub in enumerate(norm_subs):
        sname_norm = _norm(sub.substance_name)
        cands = sub_candidates[idx]

        if not norm_subs or not generic_name.strip():
            results.append(
                IngredientStrengthResult(
                    substance_id=sub.substance_id,
                    substance_name=sub.substance_name,
                    strength_text=None,
                    status="missing",
                    match_type=None,
                    generic_clause_order=None,
                    reason="missing_generic_name",
                )
            )
            continue

        if sub_name_counts.get(sname_norm, 0) > 1 or len(cands) > 1:
            results.append(
                IngredientStrengthResult(
                    substance_id=sub.substance_id,
                    substance_name=sub.substance_name,
                    strength_text=None,
                    status="ambiguous",
                    match_type=None,
                    generic_clause_order=None,
                    reason="repeated_or_dual_release" if is_dual_release or has_repeated else "multiple_clause_matches",
                )
            )
            continue

        if len(cands) == 0:
            has_any_digit = bool(re.search(r"\d", generic_name))
            status: MappingStatus = "unsupported" if has_any_digit else "missing"
            results.append(
                IngredientStrengthResult(
                    substance_id=sub.substance_id,
                    substance_name=sub.substance_name,
                    strength_text=None,
                    status=status,
                    match_type=None,
                    generic_clause_order=None,
                    reason="unmatched_ingredient_clause" if has_any_digit else "no_strength_in_generic",
                )
            )
            continue

        clause, match_type = cands[0]
        # Collision check: multiple distinct substances matched the same clause
        if len(clause_matched_subs.get(clause.clause_order, [])) > 1:
            results.append(
                IngredientStrengthResult(
                    substance_id=sub.substance_id,
                    substance_name=sub.substance_name,
                    strength_text=None,
                    status="ambiguous",
                    match_type=None,
                    generic_clause_order=clause.clause_order,
                    reason="clause_collision",
                )
            )
            continue

        if clause.strength_text is None:
            has_digit = bool(re.search(r"\d", clause.raw_clause))
            if clause.denominator_truncated:
                reason = "unsupported_denominator_unit"
            elif has_digit:
                reason = "unsupported_strength_unit"
            else:
                reason = "missing_strength_value"
            results.append(
                IngredientStrengthResult(
                    substance_id=sub.substance_id,
                    substance_name=sub.substance_name,
                    strength_text=None,
                    status="unsupported" if (has_digit or clause.denominator_truncated) else "missing",
                    match_type=match_type,
                    generic_clause_order=clause.clause_order,
                    reason=reason,
                )
            )
            continue

        # Preserve explicit "(as ...)" qualifier when matched via parenthetical
        if match_type == "parenthetical_as" and clause.parenthetical_as:
            final_strength = f"{clause.strength_text} (as {clause.parenthetical_as})"
        else:
            final_strength = clause.strength_text

        results.append(
            IngredientStrengthResult(
                substance_id=sub.substance_id,
                substance_name=sub.substance_name,
                strength_text=final_strength,
                status="source_matched",
                match_type=match_type,
                generic_clause_order=clause.clause_order,
                reason=None,
            )
        )

    # Order output by Generic Name clause order (unmatched last, preserving input order)
    results_sorted = sorted(
        results,
        key=lambda r: (r.generic_clause_order is None, r.generic_clause_order or 0),
    )

    statuses = {r.status for r in results_sorted}
    if not results_sorted:
        overall: MappingStatus = "missing"
    elif statuses == {"source_matched"}:
        overall = "source_matched"
    elif "ambiguous" in statuses:
        overall = "ambiguous"
    elif "unsupported" in statuses:
        overall = "unsupported"
    else:
        overall = "missing"

    return ProductStrengthParseResult(
        generic_name=generic_name,
        clauses=clauses,
        ingredients=results_sorted,
        is_dual_release=is_dual_release,
        has_repeated_ingredient=has_repeated,
        overall_status=overall,
    )
