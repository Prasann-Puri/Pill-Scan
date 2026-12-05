"""Shared SQLite connection lifecycle and per-path write coordination."""

from __future__ import annotations

import sqlite3
import threading
from contextlib import contextmanager
from pathlib import Path
from typing import Callable, Iterator

ConnectionFactory = Callable[[str], sqlite3.Connection]

_REGISTRY_LOCK = threading.Lock()
_PATH_LOCKS: dict[str, threading.RLock] = {}


def get_lock_for_path(db_path: Path) -> threading.RLock:
    """Return the shared in-process RLock for a resolved SQLite database path.

    In-process Python locks coordinate threads within a single worker process
    only. Separate worker processes rely on SQLite's own file locking, WAL
    mode, and busy timeout.
    """
    resolved = str(db_path.resolve())
    with _REGISTRY_LOCK:
        lock = _PATH_LOCKS.get(resolved)
        if lock is None:
            lock = threading.RLock()
            _PATH_LOCKS[resolved] = lock
        return lock


class SqliteDatabase:
    """Manages per-path locking, transaction boundaries, and guaranteed close()."""

    def __init__(
        self,
        db_path: Path,
        *,
        foreign_keys: bool = False,
        timeout_seconds: float = 30.0,
        connection_factory: ConnectionFactory | None = None,
    ) -> None:
        self.db_path = db_path
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self.foreign_keys = foreign_keys
        self.timeout_seconds = timeout_seconds
        self._connection_factory = connection_factory
        self.lock = get_lock_for_path(db_path)

    def _open_raw(self) -> sqlite3.Connection:
        if self._connection_factory is not None:
            conn = self._connection_factory(str(self.db_path))
        else:
            conn = sqlite3.connect(
                str(self.db_path),
                timeout=self.timeout_seconds,
                check_same_thread=False,
            )
        conn.row_factory = sqlite3.Row
        if self.foreign_keys:
            conn.execute("PRAGMA foreign_keys = ON;")
        return conn

    @contextmanager
    def connection(self) -> Iterator[sqlite3.Connection]:
        """Yield a locked connection, commit or rollback, and always close."""
        with self.lock:
            conn = self._open_raw()
            try:
                yield conn
                conn.commit()
            except Exception:
                conn.rollback()
                raise
            finally:
                conn.close()
